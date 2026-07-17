#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
SCRIPT_URL="https://scripts.edi.wang/temp.sh"
INSTALL_PATH="/usr/local/bin/temp"

NVME_DEV="/dev/nvme0n1"
CPU_WARN=75
CPU_CRIT=85
SSD_WARN=60
SSD_CRIT=70
INSTALL_COMMAND=0
NO_COLOR_OUTPUT=0

GREEN=""
YELLOW=""
RED=""
GRAY=""
CYAN=""
BOLD=""
RESET=""

usage() {
    cat <<'EOF'
Show CPU, board, and NVMe SSD temperatures in a compact status table.

Usage:
  temp [options]
  bash temp.sh [options]
  sudo bash temp.sh --install [options]

Options:
  --install                 Install this script as /usr/local/bin/temp.
  --install-path <path>     Install path for --install; default is /usr/local/bin/temp.
  --nvme <path>             NVMe device to check; default is /dev/nvme0n1.
  --cpu-warn <celsius>      CPU/board warning threshold; default is 75.
  --cpu-crit <celsius>      CPU/board critical threshold; default is 85.
  --ssd-warn <celsius>      NVMe SSD warning threshold; default is 60.
  --ssd-crit <celsius>      NVMe SSD critical threshold; default is 70.
  --no-color                Disable ANSI color output.
  -h, --help                Show this help text.

Examples:
  curl -fsSL https://scripts.edi.wang/temp.sh | sudo bash -s -- --install
  temp
  temp --nvme /dev/nvme1n1
  curl -fsSL https://scripts.edi.wang/temp.sh | bash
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

as_root() {
    if (( EUID == 0 )); then
        "$@"
    else
        command_exists sudo || die "run as root or install sudo"
        sudo "$@"
    fi
}

validate_number() {
    local name="$1"
    local value="$2"

    if [[ ! "$value" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        die "$name must be a non-negative number"
    fi
}

validate_thresholds() {
    validate_number "--cpu-warn" "$CPU_WARN"
    validate_number "--cpu-crit" "$CPU_CRIT"
    validate_number "--ssd-warn" "$SSD_WARN"
    validate_number "--ssd-crit" "$SSD_CRIT"
}

init_colors() {
    if [[ -t 1 && -z "${NO_COLOR:-}" && "$NO_COLOR_OUTPUT" -eq 0 ]]; then
        GREEN=$'\033[32m'
        YELLOW=$'\033[33m'
        RED=$'\033[31m'
        GRAY=$'\033[90m'
        CYAN=$'\033[36m'
        BOLD=$'\033[1m'
        RESET=$'\033[0m'
    fi
}

get_color_by_status() {
    local status="$1"

    case "$status" in
        OK)
            printf '%s' "$GREEN"
            ;;
        WARNING)
            printf '%s' "$YELLOW"
            ;;
        CRITICAL)
            printf '%s' "$RED"
            ;;
        *)
            printf '%s' "$GRAY"
            ;;
    esac
}

print_header() {
    echo "============================================================"
    printf ' %s%sHome Server Temperature Report%s\n' "$BOLD" "$CYAN" "$RESET"
    printf ' Time: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    echo "============================================================"
    echo
    echo "+----------------+---------------------------+-------------+-----------+"
    printf "| %-14s | %-25s | %-11s | %-9s |\n" "Component" "Sensor" "Temperature" "Status"
    echo "+----------------+---------------------------+-------------+-----------+"
}

print_footer() {
    echo "+----------------+---------------------------+-------------+-----------+"
}

get_status() {
    local temp="$1"
    local warn_threshold="$2"
    local crit_threshold="$3"

    awk -v t="$temp" -v w="$warn_threshold" -v c="$crit_threshold" 'BEGIN {
        if (t >= c) {
            print "CRITICAL"
        } else if (t >= w) {
            print "WARNING"
        } else {
            print "OK"
        }
    }'
}

truncate_text() {
    local text="$1"
    local max_len="$2"

    if (( ${#text} > max_len )); then
        printf '%s...\n' "${text:0:max_len-3}"
    else
        printf '%s\n' "$text"
    fi
}

print_row() {
    local component="$1"
    local sensor="$2"
    local temp="$3"
    local status="$4"
    local color
    local temp_padded
    local status_padded

    component="$(truncate_text "$component" 14)"
    sensor="$(truncate_text "$sensor" 25)"
    color="$(get_color_by_status "$status")"
    temp_padded="$(printf "%-11s" "$temp")"
    status_padded="$(printf "%-9s" "$status")"

    printf "| %-14s | %-25s | " "$component" "$sensor"
    printf '%s%s%s' "$color" "$temp_padded" "$RESET"
    printf " | "
    printf '%s%s%s' "$color" "$status_padded" "$RESET"
    printf " |\n"
}

extract_celsius_from_line() {
    local line="$1"

    printf '%s\n' "$line" \
        | grep -oE '[+-]?[0-9]+([.][0-9]+)?[^0-9]*C' \
        | head -n1 \
        | grep -oE '[+-]?[0-9]+([.][0-9]+)?' \
        | sed 's/^+//'
}

check_cpu_board_temp() {
    if ! command_exists sensors; then
        print_row "CPU/Board" "lm-sensors" "N/A" "MISSING"
        return
    fi

    local found=0

    while IFS= read -r line; do
        if [[ "$line" != *":"* ]]; then
            continue
        fi

        local sensor
        local temp
        sensor="$(printf '%s\n' "$line" | cut -d: -f1 | xargs)"
        temp="$(extract_celsius_from_line "$line" || true)"

        if [[ -n "$sensor" && -n "$temp" ]]; then
            local status
            status="$(get_status "$temp" "$CPU_WARN" "$CPU_CRIT")"
            print_row "CPU/Board" "$sensor" "${temp} C" "$status"
            found=1
        fi
    done < <(sensors 2>/dev/null)

    if [[ "$found" -eq 0 ]]; then
        print_row "CPU/Board" "No sensor data" "N/A" "UNKNOWN"
    fi
}

run_smartctl() {
    if (( EUID == 0 )); then
        smartctl -a "$NVME_DEV"
        return
    fi

    if command_exists sudo; then
        sudo smartctl -a "$NVME_DEV"
        return
    fi

    smartctl -a "$NVME_DEV"
}

check_nvme_temp() {
    if [[ ! -e "$NVME_DEV" ]]; then
        print_row "NVMe SSD" "$NVME_DEV" "N/A" "NOT FOUND"
        return
    fi

    if ! command_exists smartctl; then
        print_row "NVMe SSD" "smartctl" "N/A" "MISSING"
        return
    fi

    local found=0

    while IFS= read -r line; do
        if ! printf '%s\n' "$line" | grep -qi "Temperature"; then
            continue
        fi

        local sensor
        local temp
        sensor="$(printf '%s\n' "$line" | cut -d: -f1 | xargs)"
        temp="$(extract_celsius_from_line "$line" || true)"

        if [[ -n "$sensor" && -n "$temp" ]]; then
            local status
            status="$(get_status "$temp" "$SSD_WARN" "$SSD_CRIT")"
            print_row "NVMe SSD" "$sensor" "${temp} C" "$status"
            found=1
        fi
    done < <(run_smartctl 2>/dev/null || true)

    if [[ "$found" -eq 0 ]]; then
        print_row "NVMe SSD" "No temperature data" "N/A" "UNKNOWN"
    fi
}

install_temp_command() {
    local temp_file
    local install_dir

    install_dir="$(dirname "$INSTALL_PATH")"
    temp_file="$(mktemp)"

    if [[ -r "$0" && "$0" != "bash" && "$0" != "sh" ]]; then
        cp "$0" "$temp_file"
    else
        command_exists curl || die "curl is required to install from $SCRIPT_URL"
        curl -fsSL "$SCRIPT_URL" -o "$temp_file"
    fi

    as_root install -d -m 0755 "$install_dir"
    as_root install -m 0755 "$temp_file" "$INSTALL_PATH"
    rm -f "$temp_file"

    log "installed $INSTALL_PATH"

    case ":$PATH:" in
        *":$install_dir:"*)
            ;;
        *)
            warn "$install_dir is not in PATH for this shell"
            ;;
    esac

    log "run: temp"
}

show_temperature_report() {
    init_colors
    print_header
    check_cpu_board_temp
    check_nvme_temp
    print_footer

    echo
    echo "Thresholds:"
    printf ' CPU/Board: %sOK < %s C%s, %sWARNING >= %s C%s, %sCRITICAL >= %s C%s\n' \
        "$GREEN" "$CPU_WARN" "$RESET" \
        "$YELLOW" "$CPU_WARN" "$RESET" \
        "$RED" "$CPU_CRIT" "$RESET"
    printf ' NVMe SSD : %sOK < %s C%s, %sWARNING >= %s C%s, %sCRITICAL >= %s C%s\n' \
        "$GREEN" "$SSD_WARN" "$RESET" \
        "$YELLOW" "$SSD_WARN" "$RESET" \
        "$RED" "$SSD_CRIT" "$RESET"
    echo
    printf 'NVMe device: %s\n' "$NVME_DEV"
}

parse_args() {
    local nvme_set=0

    while (( $# )); do
        case "$1" in
            --install)
                INSTALL_COMMAND=1
                ;;
            --install-path)
                shift
                [[ $# -gt 0 ]] || die "--install-path requires a value"
                INSTALL_PATH="$1"
                ;;
            --install-path=*)
                INSTALL_PATH="${1#*=}"
                ;;
            --nvme)
                shift
                [[ $# -gt 0 ]] || die "--nvme requires a value"
                NVME_DEV="$1"
                nvme_set=1
                ;;
            --nvme=*)
                NVME_DEV="${1#*=}"
                nvme_set=1
                ;;
            --cpu-warn)
                shift
                [[ $# -gt 0 ]] || die "--cpu-warn requires a value"
                CPU_WARN="$1"
                ;;
            --cpu-warn=*)
                CPU_WARN="${1#*=}"
                ;;
            --cpu-crit)
                shift
                [[ $# -gt 0 ]] || die "--cpu-crit requires a value"
                CPU_CRIT="$1"
                ;;
            --cpu-crit=*)
                CPU_CRIT="${1#*=}"
                ;;
            --ssd-warn)
                shift
                [[ $# -gt 0 ]] || die "--ssd-warn requires a value"
                SSD_WARN="$1"
                ;;
            --ssd-warn=*)
                SSD_WARN="${1#*=}"
                ;;
            --ssd-crit)
                shift
                [[ $# -gt 0 ]] || die "--ssd-crit requires a value"
                SSD_CRIT="$1"
                ;;
            --ssd-crit=*)
                SSD_CRIT="${1#*=}"
                ;;
            --no-color)
                NO_COLOR_OUTPUT=1
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            -*)
                die "unknown option: $1"
                ;;
            *)
                if (( nvme_set )); then
                    die "unexpected argument: $1"
                fi

                NVME_DEV="$1"
                nvme_set=1
                ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"
    validate_thresholds

    if (( INSTALL_COMMAND )); then
        install_temp_command
        return
    fi

    show_temperature_report
}

main "$@"
