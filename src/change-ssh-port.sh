#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
CONFIG_FILE="/etc/ssh/sshd_config"
PORT="2022"
DRY_RUN=0
BACKUP_FILE=""

usage() {
    cat <<'EOF'
Change the OpenSSH server port on Ubuntu Server.

Usage:
  sudo bash change-ssh-port.sh [options]

Options:
  --port <port>   TCP port to set for sshd; default is 2022.
  --dry-run       Print the planned actions without changing the system.
  -h, --help      Show this help text.

Examples:
  sudo bash change-ssh-port.sh
  sudo bash change-ssh-port.sh --port 2222
  sudo bash change-ssh-port.sh --dry-run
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

print_command() {
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
}

as_root() {
    if (( DRY_RUN )); then
        print_command "$@"
        return 0
    fi

    if (( EUID == 0 )); then
        "$@"
    else
        sudo "$@"
    fi
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

require_root_path() {
    if (( DRY_RUN )); then
        return
    fi

    if (( EUID != 0 )) && ! command_exists sudo; then
        die "run as root or install sudo"
    fi
}

check_target_system() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release

        if [[ "${ID:-}" != "ubuntu" ]]; then
            warn "this script is intended for Ubuntu Server; detected ID=${ID:-unknown}"
        fi
    else
        warn "cannot read /etc/os-release; continuing without distribution check"
    fi
}

validate_port() {
    local port_number

    if [[ ! "$PORT" =~ ^[0-9]+$ ]]; then
        die "--port must be a TCP port from 1 to 65535"
    fi

    port_number=$((10#$PORT))
    if (( port_number < 1 || port_number > 65535 )); then
        die "--port must be a TCP port from 1 to 65535"
    fi

    PORT="$port_number"
}

find_sshd() {
    if command_exists sshd; then
        command -v sshd
        return
    fi

    if [[ -x /usr/sbin/sshd ]]; then
        printf '/usr/sbin/sshd\n'
        return
    fi

    die "sshd was not found; install openssh-server first"
}

ensure_runtime_directory() {
    if (( DRY_RUN )); then
        log "would ensure /run/sshd exists"
        return
    fi

    as_root install -d -m 0755 /run/sshd
}

prepare_systemd_listener() {
    if (( DRY_RUN )); then
        if [[ "$PORT" != "22" ]]; then
            log "would disable ssh.socket and enable ssh.service when present so Port $PORT is honored"
        fi
        return
    fi

    if [[ "$PORT" == "22" ]] || ! command_exists systemctl; then
        return
    fi

    if systemctl list-unit-files ssh.socket --no-legend 2>/dev/null | grep -q '^ssh.socket'; then
        log "disabling ssh.socket so sshd_config Port $PORT is honored"
        as_root systemctl disable --now ssh.socket
        as_root systemctl enable ssh.service
    fi
}

update_config() {
    local tmp
    local new_tmp
    local timestamp

    if (( DRY_RUN )); then
        log "would set Port $PORT in $CONFIG_FILE"
        log "would create a timestamped backup of $CONFIG_FILE"
        return
    fi

    [[ -f "$CONFIG_FILE" ]] || die "config file not found: $CONFIG_FILE"

    tmp="$(mktemp)"
    new_tmp="$(mktemp)"
    timestamp="$(date +%Y%m%d%H%M%S)"
    BACKUP_FILE="${CONFIG_FILE}.bak.${timestamp}"

    as_root cp "$CONFIG_FILE" "$tmp"
    awk -v port="$PORT" '
        BEGIN { changed = 0 }
        /^[[:space:]]*#?[[:space:]]*Port([[:space:]]|$)/ {
            if (!changed) {
                print "Port " port
                changed = 1
                next
            }
        }
        { print }
        END {
            if (!changed) {
                print "Port " port
            }
        }
    ' "$tmp" > "$new_tmp"

    as_root cp "$CONFIG_FILE" "$BACKUP_FILE"
    as_root install -m 0644 "$new_tmp" "$CONFIG_FILE"
    rm -f "$tmp" "$new_tmp"

    log "updated $CONFIG_FILE"
    log "backup saved to $BACKUP_FILE"
}

validate_config() {
    local sshd_bin

    if (( DRY_RUN )); then
        log "would validate SSH configuration with sshd -t"
        return
    fi

    sshd_bin="$(find_sshd)"
    as_root "$sshd_bin" -t -f "$CONFIG_FILE"
}

restore_backup() {
    if [[ -n "$BACKUP_FILE" && -f "$BACKUP_FILE" ]]; then
        warn "restoring $CONFIG_FILE from $BACKUP_FILE"
        as_root install -m 0644 "$BACKUP_FILE" "$CONFIG_FILE"
    fi
}

restart_ssh() {
    local service

    if (( DRY_RUN )); then
        log "would restart ssh.service"
        return
    fi

    command_exists systemctl || die "systemctl is required to restart SSH"

    if systemctl list-unit-files ssh.service --no-legend 2>/dev/null | grep -q '^ssh.service'; then
        service="ssh.service"
    elif systemctl list-unit-files sshd.service --no-legend 2>/dev/null | grep -q '^sshd.service'; then
        service="sshd.service"
    else
        die "SSH systemd service was not found"
    fi

    as_root systemctl restart "$service"
    log "restarted $service"
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --port)
                shift
                [[ $# -gt 0 ]] || die "--port requires a value"
                PORT="$1"
                ;;
            --port=*)
                PORT="${1#*=}"
                ;;
            --dry-run)
                DRY_RUN=1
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
    validate_port
    require_root_path
    check_target_system

    update_config
    ensure_runtime_directory

    if ! validate_config; then
        restore_backup
        die "SSH configuration validation failed"
    fi

    prepare_systemd_listener

    if ! restart_ssh; then
        restore_backup
        if (( ! DRY_RUN )); then
            restart_ssh || warn "could not restart SSH after restoring backup"
        fi
        die "SSH restart failed; backup was restored"
    fi

    log "SSH port set to $PORT"
    warn "update any firewall, cloud security group, and client connection settings for port $PORT"
}

main "$@"
