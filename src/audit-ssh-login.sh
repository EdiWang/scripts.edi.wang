#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
SINCE="24 hours ago"
LINES="10000"
TOP="10"
SOURCE="auto"
CUSTOM_LOG_FILE=""
LOG_FILE=""
EVENTS_FILE=""
AWK_BIN="awk"
HEAD_BIN="head"
SORT_BIN="sort"
TAIL_BIN="tail"

usage() {
    cat <<'EOF'
Audit recent OpenSSH login activity.

Usage:
  bash audit-ssh-login.sh [options]

Options:
  --since <time>       Time range for journalctl; default is "24 hours ago".
  --lines <count>      Number of lines to read from auth log files when journalctl is unavailable; default is 10000.
  --top <count>        Number of rows to show per summary table; default is 10.
  --source <source>    Log source: auto, journal, or file; default is auto.
  --log-file <path>    Read a specific SSH auth log file instead of journalctl or default auth logs.
  -h, --help           Show this help text.

Examples:
  bash audit-ssh-login.sh
  bash audit-ssh-login.sh --since "7 days ago" --top 20
  bash audit-ssh-login.sh --log-file /tmp/auth.log
  sudo bash audit-ssh-login.sh --source file --lines 50000
EOF
}

log() {
    printf '[%s] %s\n' "$SCRIPT_NAME" "$*"
}

warn() {
    printf '[%s] warning: %s\n' "$SCRIPT_NAME" "$*" >&2
}

die() {
    printf '[%s] error: %s\n' "$SCRIPT_NAME" "$*" >&2
    exit 1
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

resolve_tool() {
    local tool_name="$1"
    local candidate

    for candidate in "/usr/bin/$tool_name" "/bin/$tool_name"; do
        if [[ -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return
        fi
    done

    command_exists "$tool_name" || die "$tool_name is required"
    command -v "$tool_name"
}

resolve_required_tools() {
    AWK_BIN="$(resolve_tool awk)"
    HEAD_BIN="$(resolve_tool head)"
    SORT_BIN="$(resolve_tool sort)"
    TAIL_BIN="$(resolve_tool tail)"
}

cleanup() {
    if [[ -n "$LOG_FILE" && -f "$LOG_FILE" ]]; then
        rm -f "$LOG_FILE"
    fi

    if [[ -n "$EVENTS_FILE" && -f "$EVENTS_FILE" ]]; then
        rm -f "$EVENTS_FILE"
    fi
}

validate_positive_integer() {
    local name="$1"
    local value="$2"

    if [[ ! "$value" =~ ^[0-9]+$ ]] || (( 10#$value < 1 )); then
        die "$name must be a positive integer"
    fi
}

validate_args() {
    validate_positive_integer "--lines" "$LINES"
    validate_positive_integer "--top" "$TOP"

    case "$SOURCE" in
        auto|journal|file)
            ;;
        *)
            die "--source must be one of: auto, journal, file"
            ;;
    esac
}

collect_from_journal() {
    local output_file="$1"

    command_exists journalctl || return 1

    journalctl --no-pager --since "$SINCE" -o short-iso \
        -u ssh.service -u sshd.service > "$output_file" 2>/dev/null || true

    if [[ -s "$output_file" ]]; then
        return 0
    fi

    journalctl --no-pager --since "$SINCE" -o short-iso \
        -t sshd -t ssh > "$output_file" 2>/dev/null || true

    [[ -s "$output_file" ]]
}

collect_from_files() {
    local output_file="$1"
    local found=0
    local log_path
    local readable_found=0
    local paths=(
        /var/log/auth.log
        /var/log/auth.log.1
        /var/log/secure
        /var/log/secure.1
    )

    : > "$output_file"

    for log_path in "${paths[@]}"; do
        if [[ ! -e "$log_path" ]]; then
            continue
        fi

        found=1
        if [[ -r "$log_path" ]]; then
            readable_found=1
            "$TAIL_BIN" -n "$LINES" "$log_path" >> "$output_file"
        else
            warn "cannot read $log_path; rerun with sudo for complete results"
        fi
    done

    if (( ! found )); then
        return 1
    fi

    (( readable_found )) && [[ -s "$output_file" ]]
}

collect_logs() {
    LOG_FILE="$(mktemp)"

    if [[ -n "$CUSTOM_LOG_FILE" ]]; then
        [[ -r "$CUSTOM_LOG_FILE" ]] || die "cannot read log file: $CUSTOM_LOG_FILE"
        "$TAIL_BIN" -n "$LINES" "$CUSTOM_LOG_FILE" > "$LOG_FILE"
        [[ -s "$LOG_FILE" ]] || die "log file is empty: $CUSTOM_LOG_FILE"
        log "source: $CUSTOM_LOG_FILE, last $LINES lines"
        return
    fi

    case "$SOURCE" in
        journal)
            collect_from_journal "$LOG_FILE" || die "no SSH logs found in journalctl for --since '$SINCE'"
            log "source: journalctl, since: $SINCE"
            ;;
        file)
            collect_from_files "$LOG_FILE" || die "no readable SSH auth logs found under /var/log"
            log "source: auth log files, last $LINES lines per file"
            ;;
        auto)
            if collect_from_journal "$LOG_FILE"; then
                log "source: journalctl, since: $SINCE"
            elif collect_from_files "$LOG_FILE"; then
                log "source: auth log files, last $LINES lines per file"
            else
                die "no readable SSH logs found; rerun with sudo or use --source journal/file explicitly"
            fi
            ;;
    esac
}

generate_events() {
    EVENTS_FILE="$(mktemp)"

    "$AWK_BIN" '
        function trim(value) {
            sub(/^[[:space:]]+/, "", value)
            sub(/[[:space:]]+$/, "", value)
            return value
        }

        function timestamp(line, value) {
            value = line
            if (value ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) {
                return substr(value, 1, 19)
            }

            return substr(value, 1, 15)
        }

        function first_word(value) {
            value = trim(value)
            sub(/[[:space:]].*$/, "", value)
            return value
        }

        function after_from(value) {
            sub(/^.* from /, "", value)
            sub(/[[:space:]]+port[[:space:]].*$/, "", value)
            sub(/[[:space:]].*$/, "", value)
            return value
        }

        function add_ip_event(ip, success_delta, failed_delta, invalid_delta) {
            if (ip == "") {
                return
            }

            ip_success[ip] += success_delta
            ip_failed[ip] += failed_delta
            ip_invalid[ip] += invalid_delta
        }

        /sshd|ssh/ {
            line = $0
            seen = timestamp(line)

            if (index(line, "Accepted ") && index(line, " for ") && index(line, " from ")) {
                method = line
                sub(/^.*Accepted /, "", method)
                sub(/ for .*$/, "", method)

                user = line
                sub(/^.* for /, "", user)
                sub(/ from .*$/, "", user)
                user = trim(user)

                ip = after_from(line)
                key = user "\t" ip "\t" method
                success[key]++
                success_last[key] = seen
                add_ip_event(ip, 1, 0, 0)
                next
            }

            if (index(line, "Failed ") && index(line, " for ") && index(line, " from ")) {
                method = line
                sub(/^.*Failed /, "", method)
                sub(/ for .*$/, "", method)

                details = line
                sub(/^.*Failed [^ ]+ for /, "", details)
                invalid_user = 0

                if (details ~ /^invalid user /) {
                    invalid_user = 1
                    sub(/^invalid user /, "", details)
                }

                user = details
                sub(/ from .*$/, "", user)
                user = trim(user)

                ip = after_from(line)
                key = user "\t" ip "\t" method
                failed[key]++
                failed_last[key] = seen
                add_ip_event(ip, 0, 1, 0)

                if (invalid_user) {
                    invalid_key = user "\t" ip
                    invalid[invalid_key]++
                    invalid_last[invalid_key] = seen
                    add_ip_event(ip, 0, 0, 1)
                }
                next
            }

            if (index(line, "Invalid user ") && index(line, " from ")) {
                details = line
                sub(/^.*Invalid user /, "", details)

                user = details
                sub(/ from .*$/, "", user)
                user = trim(user)

                ip = after_from(line)
                invalid_key = user "\t" ip
                invalid[invalid_key]++
                invalid_last[invalid_key] = seen
                add_ip_event(ip, 0, 0, 1)
                next
            }

            if (index(line, "authentication failure") && index(line, "rhost=")) {
                user = line
                if (user ~ /user=/) {
                    sub(/^.*user=/, "", user)
                    sub(/[[:space:]].*$/, "", user)
                } else {
                    user = "unknown"
                }

                ip = line
                sub(/^.*rhost=/, "", ip)
                sub(/[[:space:]].*$/, "", ip)
                ip = trim(ip)

                key = user "\t" ip "\tpam"
                failed[key]++
                failed_last[key] = seen
                add_ip_event(ip, 0, 1, 0)
                next
            }
        }

        END {
            for (key in success) {
                print "success\t" success[key] "\t" key "\t" success_last[key]
            }

            for (key in failed) {
                print "failed\t" failed[key] "\t" key "\t" failed_last[key]
            }

            for (key in invalid) {
                print "invalid\t" invalid[key] "\t" key "\t" invalid_last[key]
            }

            for (ip in ip_success) {
                total = ip_success[ip] + ip_failed[ip] + ip_invalid[ip]
                print "ip\t" total "\t" ip "\t" ip_success[ip] "\t" ip_failed[ip] "\t" ip_invalid[ip]
            }

            for (ip in ip_failed) {
                if (!(ip in ip_success)) {
                    total = ip_failed[ip] + ip_invalid[ip]
                    print "ip\t" total "\t" ip "\t0\t" ip_failed[ip] "\t" ip_invalid[ip]
                }
            }

            for (ip in ip_invalid) {
                if (!(ip in ip_success) && !(ip in ip_failed)) {
                    print "ip\t" ip_invalid[ip] "\t" ip "\t0\t0\t" ip_invalid[ip]
                }
            }
        }
    ' "$LOG_FILE" > "$EVENTS_FILE"
}

print_title() {
    printf '\n%s\n' "$1"
    printf '%s\n' "------------------------------------------------------------"
}

print_success_table() {
    local rows

    print_title "Successful logins"
    rows="$("$AWK_BIN" -F '\t' '$1 == "success" { print $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6 }' "$EVENTS_FILE" | "$SORT_BIN" -t "$(printf '\t')" -k1,1nr | "$HEAD_BIN" -n "$TOP")"

    if [[ -z "$rows" ]]; then
        printf 'No successful SSH logins were found in the selected logs.\n'
        return
    fi

    printf '%-7s %-24s %-40s %-14s %s\n' "Count" "User" "Source" "Method" "Last seen"
    while IFS=$'\t' read -r count user ip method last_seen; do
        printf '%-7s %-24s %-40s %-14s %s\n' "$count" "$user" "$ip" "$method" "$last_seen"
    done <<< "$rows"
}

print_failed_table() {
    local rows

    print_title "Failed login attempts"
    rows="$("$AWK_BIN" -F '\t' '$1 == "failed" { print $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6 }' "$EVENTS_FILE" | "$SORT_BIN" -t "$(printf '\t')" -k1,1nr | "$HEAD_BIN" -n "$TOP")"

    if [[ -z "$rows" ]]; then
        printf 'No failed SSH login attempts were found in the selected logs.\n'
        return
    fi

    printf '%-7s %-24s %-40s %-14s %s\n' "Count" "User" "Source" "Method" "Last seen"
    while IFS=$'\t' read -r count user ip method last_seen; do
        printf '%-7s %-24s %-40s %-14s %s\n' "$count" "$user" "$ip" "$method" "$last_seen"
    done <<< "$rows"
}

print_invalid_user_table() {
    local rows

    print_title "Invalid user probes"
    rows="$("$AWK_BIN" -F '\t' '$1 == "invalid" { print $2 "\t" $3 "\t" $4 "\t" $5 }' "$EVENTS_FILE" | "$SORT_BIN" -t "$(printf '\t')" -k1,1nr | "$HEAD_BIN" -n "$TOP")"

    if [[ -z "$rows" ]]; then
        printf 'No invalid SSH usernames were found in the selected logs.\n'
        return
    fi

    printf '%-7s %-24s %-40s %s\n' "Count" "User" "Source" "Last seen"
    while IFS=$'\t' read -r count user ip last_seen; do
        printf '%-7s %-24s %-40s %s\n' "$count" "$user" "$ip" "$last_seen"
    done <<< "$rows"
}

print_ip_table() {
    local rows

    print_title "Top source addresses"
    rows="$("$AWK_BIN" -F '\t' '$1 == "ip" { print $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6 }' "$EVENTS_FILE" | "$SORT_BIN" -t "$(printf '\t')" -k1,1nr | "$HEAD_BIN" -n "$TOP")"

    if [[ -z "$rows" ]]; then
        printf 'No SSH source addresses were found in the selected logs.\n'
        return
    fi

    printf '%-7s %-40s %-9s %-9s %-9s\n' "Total" "Source" "Success" "Failed" "Invalid"
    while IFS=$'\t' read -r total ip success failed invalid; do
        printf '%-7s %-40s %-9s %-9s %-9s\n' "$total" "$ip" "$success" "$failed" "$invalid"
    done <<< "$rows"
}

print_report() {
    printf 'SSH login audit\n'
    printf 'Generated: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf 'Top rows:  %s\n' "$TOP"

    if [[ ! -s "$EVENTS_FILE" ]]; then
        printf '\nNo recognized SSH login events were found in the selected logs.\n'
        return
    fi

    print_ip_table
    print_success_table
    print_failed_table
    print_invalid_user_table
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --since)
                shift
                [[ $# -gt 0 ]] || die "--since requires a value"
                SINCE="$1"
                ;;
            --since=*)
                SINCE="${1#*=}"
                ;;
            --lines)
                shift
                [[ $# -gt 0 ]] || die "--lines requires a value"
                LINES="$1"
                ;;
            --lines=*)
                LINES="${1#*=}"
                ;;
            --top)
                shift
                [[ $# -gt 0 ]] || die "--top requires a value"
                TOP="$1"
                ;;
            --top=*)
                TOP="${1#*=}"
                ;;
            --source)
                shift
                [[ $# -gt 0 ]] || die "--source requires a value"
                SOURCE="$1"
                ;;
            --source=*)
                SOURCE="${1#*=}"
                ;;
            --log-file)
                shift
                [[ $# -gt 0 ]] || die "--log-file requires a value"
                CUSTOM_LOG_FILE="$1"
                ;;
            --log-file=*)
                CUSTOM_LOG_FILE="${1#*=}"
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "unknown option: $1"
                ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"
    validate_args
    resolve_required_tools
    trap cleanup EXIT

    collect_logs
    generate_events
    print_report
}

main "$@"
