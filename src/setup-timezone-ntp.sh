#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
TIMEZONE="Asia/Shanghai"
NTP_BACKEND="timesyncd"
NTP_SERVERS=""
DRY_RUN=0
NEEDS_APT_UPDATE=1

usage() {
    cat <<'EOF'
Configure the system timezone and NTP synchronization on Linux.

Usage:
  sudo bash setup-timezone-ntp.sh [options]

Options:
  --timezone <name>       IANA timezone name; default is Asia/Shanghai.
  --ntp <backend>         NTP backend: timesyncd, chrony, or none; default is timesyncd.
  --servers <servers>     Comma-separated NTP servers to configure for the selected backend.
  --dry-run               Print the planned actions without changing the system.
  -h, --help              Show this help text.

Examples:
  sudo bash setup-timezone-ntp.sh
  sudo bash setup-timezone-ntp.sh --timezone UTC
  sudo bash setup-timezone-ntp.sh --timezone Asia/Taipei --servers time.cloudflare.com,time.google.com
  sudo bash setup-timezone-ntp.sh --ntp chrony --servers ntp.ubuntu.com
  sudo bash setup-timezone-ntp.sh --dry-run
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

systemd_unit_exists() {
    local unit="$1"

    command_exists systemctl || return 1
    systemctl list-unit-files "$unit" --no-legend --no-pager 2>/dev/null \
        | awk -v unit="$unit" '$1 == unit && $2 != "bad" { found = 1 } END { exit found ? 0 : 1 }'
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
    if ! command_exists timedatectl; then
        if (( DRY_RUN )); then
            warn "timedatectl is required on the target host; continuing because --dry-run is set"
        else
            die "timedatectl is required; this script expects a systemd-based Linux host"
        fi
    fi

    if ! command_exists systemctl; then
        if (( DRY_RUN )); then
            warn "systemctl is required on the target host; continuing because --dry-run is set"
        else
            die "systemctl is required; this script expects a systemd-based Linux host"
        fi
    fi

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release

        case "${ID:-}" in
            ubuntu|debian)
                ;;
            *)
                warn "this script is tested for Ubuntu and Debian; detected ID=${ID:-unknown}"
                ;;
        esac
    else
        warn "cannot read /etc/os-release; continuing without distribution check"
    fi
}

validate_timezone() {
    if [[ -z "$TIMEZONE" || "$TIMEZONE" == /* || "$TIMEZONE" == *..* ]]; then
        die "--timezone must be an IANA timezone name such as UTC or Asia/Taipei"
    fi

    if [[ "$TIMEZONE" != "UTC" && ! -f "/usr/share/zoneinfo/$TIMEZONE" ]]; then
        if (( DRY_RUN )); then
            warn "timezone file /usr/share/zoneinfo/$TIMEZONE was not found; continuing because --dry-run is set"
            return
        fi

        die "timezone file not found: /usr/share/zoneinfo/$TIMEZONE"
    fi
}

validate_ntp_backend() {
    case "$NTP_BACKEND" in
        timesyncd|chrony|none)
            ;;
        *)
            die "--ntp must be one of: timesyncd, chrony, none"
            ;;
    esac
}

normalize_ntp_servers() {
    local server
    local normalized=""

    NTP_SERVERS="${NTP_SERVERS//,/ }"

    for server in $NTP_SERVERS; do
        if [[ "$server" == *[!A-Za-z0-9._:-]* ]]; then
            die "invalid NTP server: $server"
        fi

        normalized+="${normalized:+ }$server"
    done

    NTP_SERVERS="$normalized"
}

install_package() {
    local package_name="$1"

    if ! command_exists apt-get; then
        if (( DRY_RUN )); then
            log "would install $package_name with apt-get when needed"
            return
        fi

        die "apt-get is required to install $package_name; install it manually and rerun this script"
    fi

    if (( NEEDS_APT_UPDATE )); then
        log "updating APT package indexes"
        as_root apt-get update
        NEEDS_APT_UPDATE=0
    fi

    log "installing $package_name"
    as_root apt-get install -y "$package_name"
}

set_timezone() {
    log "setting timezone to $TIMEZONE"
    as_root timedatectl set-timezone "$TIMEZONE"
}

ensure_timesyncd() {
    if systemd_unit_exists systemd-timesyncd.service; then
        return
    fi

    install_package systemd-timesyncd
}

write_timesyncd_servers() {
    local config_dir="/etc/systemd/timesyncd.conf.d"
    local config_file="$config_dir/99-custom-ntp.conf"

    if [[ -z "$NTP_SERVERS" ]]; then
        return
    fi

    log "configuring systemd-timesyncd NTP servers: $NTP_SERVERS"

    if (( DRY_RUN )); then
        log "would write $config_file"
        return
    fi

    as_root install -d -m 0755 "$config_dir"
    printf '[Time]\nNTP=%s\n' "$NTP_SERVERS" | as_root tee "$config_file" >/dev/null
}

configure_timesyncd() {
    ensure_timesyncd
    write_timesyncd_servers

    log "enabling NTP synchronization with systemd-timesyncd"
    as_root systemctl enable --now systemd-timesyncd.service

    if [[ -n "$NTP_SERVERS" ]]; then
        as_root systemctl restart systemd-timesyncd.service
    fi
}

ensure_chrony() {
    if systemd_unit_exists chrony.service || systemd_unit_exists chronyd.service; then
        return
    fi

    install_package chrony
}

chrony_service_name() {
    if systemd_unit_exists chrony.service; then
        printf 'chrony.service\n'
        return
    fi

    if systemd_unit_exists chronyd.service; then
        printf 'chronyd.service\n'
        return
    fi

    if (( DRY_RUN )); then
        printf 'chrony.service\n'
        return
    fi

    die "chrony systemd service was not found"
}

write_chrony_servers() {
    local config_file="/etc/chrony/chrony.conf"
    local config_dir="/etc/chrony/conf.d"
    local custom_file="$config_dir/99-custom-ntp.conf"
    local server
    local timestamp
    local tmp_file

    if [[ -z "$NTP_SERVERS" ]]; then
        return
    fi

    log "configuring chrony NTP servers: $NTP_SERVERS"

    if (( DRY_RUN )); then
        log "would ensure $config_file includes confdir $config_dir"
        log "would write $custom_file"
        return
    fi

    [[ -f "$config_file" ]] || die "chrony config file not found: $config_file"

    timestamp="$(date +%Y%m%d%H%M%S)"
    as_root cp "$config_file" "${config_file}.bak.${timestamp}"
    as_root install -d -m 0755 "$config_dir"

    if ! grep -Eq "^[[:space:]]*confdir[[:space:]]+$config_dir([[:space:]]|$)" "$config_file"; then
        printf '\nconfdir %s\n' "$config_dir" | as_root tee -a "$config_file" >/dev/null
    fi

    tmp_file="$(mktemp)"
    for server in $NTP_SERVERS; do
        printf 'server %s iburst\n' "$server" >> "$tmp_file"
    done

    as_root install -m 0644 "$tmp_file" "$custom_file"
    rm -f "$tmp_file"
}

configure_chrony() {
    local service

    ensure_chrony
    write_chrony_servers
    service="$(chrony_service_name)"

    log "enabling NTP synchronization with $service"
    as_root systemctl enable --now "$service"

    if [[ -n "$NTP_SERVERS" ]]; then
        as_root systemctl restart "$service"
    fi
}

disable_ntp() {
    log "disabling NTP synchronization"
    as_root timedatectl set-ntp false
}

verify_configuration() {
    local synchronized

    if (( DRY_RUN )); then
        log "would verify timezone and NTP state with timedatectl"
        return
    fi

    timedatectl status

    if [[ "$(timedatectl show -p Timezone --value)" != "$TIMEZONE" ]]; then
        die "timezone was not set to $TIMEZONE"
    fi

    if [[ "$NTP_BACKEND" == "none" ]]; then
        log "timezone configured; NTP synchronization is disabled"
        return
    fi

    synchronized="$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)"
    if [[ "$synchronized" != "yes" ]]; then
        warn "NTP is enabled but the clock is not synchronized yet; this can take a few minutes"
    else
        log "NTP synchronization is active"
    fi
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --timezone)
                shift
                [[ $# -gt 0 ]] || die "--timezone requires a value"
                TIMEZONE="$1"
                ;;
            --timezone=*)
                TIMEZONE="${1#*=}"
                ;;
            --ntp)
                shift
                [[ $# -gt 0 ]] || die "--ntp requires a value"
                NTP_BACKEND="$1"
                ;;
            --ntp=*)
                NTP_BACKEND="${1#*=}"
                ;;
            --servers)
                shift
                [[ $# -gt 0 ]] || die "--servers requires a value"
                NTP_SERVERS="$1"
                ;;
            --servers=*)
                NTP_SERVERS="${1#*=}"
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
    validate_timezone
    validate_ntp_backend
    normalize_ntp_servers
    require_root_path
    check_target_system

    set_timezone

    case "$NTP_BACKEND" in
        timesyncd)
            configure_timesyncd
            ;;
        chrony)
            configure_chrony
            ;;
        none)
            disable_ntp
            ;;
    esac

    verify_configuration
}

main "$@"
