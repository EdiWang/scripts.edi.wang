#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
DRY_RUN=0
PURGE=0
PURGE_PRO_CLIENT=0

usage() {
    cat <<'EOF'
Disable Ubuntu Server telemetry and promotional messaging.

Usage:
  sudo bash disable-telemetry.sh [options]

Options:
  --dry-run            Print the actions without changing the system.
  --purge              Purge telemetry-related packages after disabling them.
  --purge-pro-client   With --purge, also remove Ubuntu Pro client packages.
                       Use only if the server does not rely on Pro, ESM,
                       Livepatch, FIPS, or other Ubuntu Pro services.
  -h, --help           Show this help text.

Examples:
  sudo bash disable-telemetry.sh
  sudo bash disable-telemetry.sh --dry-run
  sudo bash disable-telemetry.sh --purge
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

version_at_least() {
    [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}

require_root_path() {
    if (( EUID != 0 )) && ! command_exists sudo; then
        die "run as root or install sudo"
    fi
}

check_target_system() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release

        if [[ "${ID:-}" != "ubuntu" ]]; then
            warn "this script is intended for Ubuntu Server 24.04+; detected ID=${ID:-unknown}"
            return
        fi

        if [[ -n "${VERSION_ID:-}" ]] && ! version_at_least "$VERSION_ID" "24.04"; then
            warn "this script is intended for Ubuntu 24.04+; detected VERSION_ID=$VERSION_ID"
        fi
    else
        warn "cannot read /etc/os-release; continuing without distribution check"
    fi
}

ensure_assignment() {
    local file="$1"
    local key="$2"
    local value="$3"
    local tmp

    if (( DRY_RUN )); then
        log "would set $key=$value in $file"
        return 0
    fi

    tmp="$(mktemp)"
    if as_root test -f "$file"; then
        as_root cp "$file" "$tmp"
    fi

    if grep -Eq "^[[:space:]]*${key}=" "$tmp"; then
        sed -i -E "s|^[[:space:]]*${key}=.*|${key}=${value}|" "$tmp"
    else
        printf '%s=%s\n' "$key" "$value" >> "$tmp"
    fi

    as_root install -m 0644 "$tmp" "$file"
    rm -f "$tmp"
}

ensure_assignment_if_present() {
    local file="$1"
    local key="$2"
    local value="$3"
    local package="${4:-}"

    if [[ -e "$file" ]] || { [[ -n "$package" ]] && package_installed "$package"; }; then
        ensure_assignment "$file" "$key" "$value"
    else
        log "config not found: $file"
    fi
}

disable_unit() {
    local unit="$1"
    local unit_files

    if ! command_exists systemctl; then
        warn "systemctl is not available; skipped $unit"
        return 0
    fi

    unit_files="$(systemctl list-unit-files "$unit" --no-legend 2>/dev/null || true)"
    if [[ -z "$unit_files" ]]; then
        log "unit not found: $unit"
        return 0
    fi

    log "disabling $unit"
    if ! as_root systemctl disable --now "$unit"; then
        warn "could not disable $unit"
    fi
}

make_non_executable() {
    local file="$1"

    if [[ ! -e "$file" ]]; then
        log "file not found: $file"
        return 0
    fi

    log "removing executable bit from $file"
    if ! as_root chmod a-x "$file"; then
        warn "could not change mode for $file"
    fi
}

package_installed() {
    command_exists dpkg-query || return 1
    dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'
}

purge_packages() {
    local packages=()
    local pkg

    if ! command_exists dpkg-query || ! command_exists apt-get; then
        die "--purge requires dpkg-query and apt-get"
    fi

    for pkg in "$@"; do
        if package_installed "$pkg"; then
            packages+=("$pkg")
        fi
    done

    if (( ${#packages[@]} == 0 )); then
        log "no matching packages are installed"
        return 0
    fi

    log "purging packages: ${packages[*]}"
    as_root env DEBIAN_FRONTEND=noninteractive apt-get purge -y "${packages[@]}"
}

disable_apport() {
    log "disabling Apport crash reporting"
    ensure_assignment_if_present /etc/default/apport enabled 0 apport
    disable_unit apport.service
}

disable_whoopsie() {
    log "disabling Whoopsie crash upload"
    ensure_assignment_if_present /etc/default/whoopsie report_crashes false whoopsie
    disable_unit whoopsie.service
}

disable_ubuntu_report() {
    log "opting out of ubuntu-report"

    if command_exists ubuntu-report; then
        if ! as_root ubuntu-report -f send no; then
            warn "ubuntu-report opt-out command failed"
        fi
    else
        log "ubuntu-report command not found"
    fi
}

disable_popularity_contest() {
    log "disabling popularity-contest participation"
    ensure_assignment_if_present /etc/popularity-contest.conf PARTICIPATE '"no"' popularity-contest
    disable_unit popularity-contest.timer
    disable_unit popularity-contest.service
}

disable_motd_news() {
    log "disabling Ubuntu MOTD news"
    ensure_assignment_if_present /etc/default/motd-news ENABLED 0
    disable_unit motd-news.timer
    disable_unit motd-news.service
    make_non_executable /etc/update-motd.d/50-motd-news
}

disable_ubuntu_pro_messages() {
    log "disabling Ubuntu Pro APT and MOTD messages"

    if command_exists pro; then
        if ! as_root pro config set apt_news=false; then
            warn "could not disable Ubuntu Pro APT news with pro"
        fi
    elif command_exists ua; then
        if ! as_root ua config set apt_news=false; then
            warn "could not disable Ubuntu Pro APT news with ua"
        fi
    else
        log "Ubuntu Pro client command not found"
    fi

    disable_unit apt-news.timer
    disable_unit apt-news.service
    make_non_executable /etc/update-motd.d/88-esm-announce
    make_non_executable /etc/update-motd.d/91-contract-ua-esm-status
}

disable_landscape_client() {
    log "disabling Landscape client"
    disable_unit landscape-client.service
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --dry-run)
                DRY_RUN=1
                ;;
            --purge)
                PURGE=1
                ;;
            --purge-pro-client)
                PURGE_PRO_CLIENT=1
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

    if (( PURGE_PRO_CLIENT && ! PURGE )); then
        die "--purge-pro-client requires --purge"
    fi
}

main() {
    parse_args "$@"
    require_root_path
    check_target_system

    disable_apport
    disable_whoopsie
    disable_ubuntu_report
    disable_popularity_contest
    disable_motd_news
    disable_ubuntu_pro_messages
    disable_landscape_client

    if (( PURGE )); then
        purge_packages \
            apport \
            apport-symptoms \
            whoopsie \
            ubuntu-report \
            popularity-contest \
            landscape-client \
            landscape-common
    else
        log "package purge skipped; pass --purge to remove telemetry packages"
    fi

    if (( PURGE_PRO_CLIENT )); then
        warn "purging Ubuntu Pro client packages can disable Pro-managed services"
        purge_packages \
            ubuntu-advantage-tools \
            ubuntu-pro-client \
            ubuntu-pro-client-l10n
    fi

    log "done"
}

main "$@"
