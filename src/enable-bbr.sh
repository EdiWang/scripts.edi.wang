#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
DRY_RUN=0
MODPROBE_BIN="modprobe"
SYSCTL_BIN="sysctl"

usage() {
    cat <<'EOF'
Enable TCP BBR congestion control on Linux.

Usage:
  sudo bash enable-bbr.sh [options]

Options:
  --dry-run       Print the planned actions without changing the system.
  -h, --help      Show this help text.

Examples:
  sudo bash enable-bbr.sh
  sudo bash enable-bbr.sh --dry-run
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

resolve_command() {
    local command_name="$1"

    if command_exists "$command_name"; then
        command -v "$command_name"
        return
    fi

    if [[ -x "/sbin/$command_name" ]]; then
        printf '/sbin/%s\n' "$command_name"
        return
    fi

    if [[ -x "/usr/sbin/$command_name" ]]; then
        printf '/usr/sbin/%s\n' "$command_name"
        return
    fi

    if (( DRY_RUN )); then
        printf '%s\n' "$command_name"
        return
    fi

    die "$command_name is required"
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

load_kernel_modules() {
    log "loading kernel modules"
    as_root "$MODPROBE_BIN" tcp_bbr
    as_root "$MODPROBE_BIN" sch_fq
}

persist_kernel_modules() {
    log "persisting kernel module load configuration"

    if (( DRY_RUN )); then
        log "would write tcp_bbr to /etc/modules-load.d/tcp_bbr.conf"
        log "would write sch_fq to /etc/modules-load.d/sch_fq.conf"
        return
    fi

    printf 'tcp_bbr\n' | as_root tee /etc/modules-load.d/tcp_bbr.conf >/dev/null
    printf 'sch_fq\n' | as_root tee /etc/modules-load.d/sch_fq.conf >/dev/null
}

configure_sysctl() {
    log "configuring sysctl defaults"

    if (( DRY_RUN )); then
        log "would write /etc/sysctl.d/99-bbr.conf"
        return
    fi

    as_root tee /etc/sysctl.d/99-bbr.conf >/dev/null <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
}

apply_sysctl() {
    log "applying sysctl configuration"
    as_root "$SYSCTL_BIN" --system
}

verify_bbr() {
    local congestion_control

    if (( DRY_RUN )); then
        log "would verify net.ipv4.tcp_congestion_control is bbr"
        return
    fi

    congestion_control="$("$SYSCTL_BIN" -n net.ipv4.tcp_congestion_control 2>/dev/null || true)"
    if [[ "$congestion_control" != "bbr" ]]; then
        die "BBR was not enabled; current congestion control is ${congestion_control:-unknown}"
    fi

    log "BBR is enabled"
}

parse_args() {
    while (( $# )); do
        case "$1" in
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
    require_root_path
    check_target_system

    MODPROBE_BIN="$(resolve_command modprobe)"
    SYSCTL_BIN="$(resolve_command sysctl)"

    load_kernel_modules
    persist_kernel_modules
    configure_sysctl
    apply_sysctl
    verify_bbr
}

main "$@"
