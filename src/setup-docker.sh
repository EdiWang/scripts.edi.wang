#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
DOCKER_DIR="/opt/docker"
INSTALL_UPDATE_COMPOSE=0
DRY_RUN=0
TARGET_USER="${SUDO_USER:-${USER:-}}"

usage() {
    cat <<'EOF'
Install Docker Engine on Linux and prepare a default Docker workspace.

Usage:
  bash setup-docker.sh [options]

Options:
  --with-update-compose   Install the global update-compose helper command.
  --docker-dir <path>     Directory to create for Docker workloads; default is /opt/docker.
  --user <name>           User to add to the docker group; default is the sudo caller or current user.
  --dry-run               Print the planned actions without changing the system.
  -h, --help              Show this help text.

Examples:
  curl -fsSL https://scripts.edi.wang/setup-docker.sh | bash
  curl -fsSL https://scripts.edi.wang/setup-docker.sh | bash -s -- --with-update-compose
  curl -fsSL https://scripts.edi.wang/setup-docker.sh | bash -s -- --dry-run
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

        case "${ID:-}" in
            ubuntu|debian|raspbian|centos|fedora|rhel)
                ;;
            *)
                warn "Docker's convenience script may not support this distribution; detected ID=${ID:-unknown}"
                ;;
        esac
    else
        warn "cannot read /etc/os-release; continuing without distribution check"
    fi
}

validate_user() {
    if [[ -z "$TARGET_USER" ]]; then
        warn "could not determine a non-root user to add to the docker group"
        return
    fi

    if (( DRY_RUN )); then
        log "would add $TARGET_USER to the docker group"
        return
    fi

    id "$TARGET_USER" >/dev/null 2>&1 || die "user not found: $TARGET_USER"
}

create_docker_dir() {
    log "creating Docker workspace at $DOCKER_DIR"
    as_root mkdir -p "$DOCKER_DIR"
}

install_docker() {
    log "installing Docker Engine with Docker's convenience script"

    if (( DRY_RUN )); then
        log "would run: curl -fsSL https://get.docker.com | sh"
        return
    fi

    command_exists curl || die "curl is required"
    curl -fsSL https://get.docker.com | as_root sh
}

add_user_to_docker_group() {
    if [[ -z "$TARGET_USER" ]]; then
        return
    fi

    log "adding $TARGET_USER to the docker group"
    as_root usermod -aG docker "$TARGET_USER"
    warn "$TARGET_USER must sign out and back in before docker group membership is active"
}

install_update_compose() {
    log "installing update-compose to /usr/local/bin/update-compose"

    if (( DRY_RUN )); then
        log "would write /usr/local/bin/update-compose"
        print_command chmod +x /usr/local/bin/update-compose
        return
    fi

    as_root tee /usr/local/bin/update-compose >/dev/null <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail

TARGET_DIR="${1:-.}"

cd "${TARGET_DIR}"

echo "[$(date '+%F %T')] Starting update in $(pwd)"

if [[ -f compose.yaml ]]; then
    COMPOSE_FILE="compose.yaml"
elif [[ -f docker-compose.yaml ]]; then
    COMPOSE_FILE="docker-compose.yaml"
elif [[ -f compose.yml ]]; then
    COMPOSE_FILE="compose.yml"
elif [[ -f docker-compose.yml ]]; then
    COMPOSE_FILE="docker-compose.yml"
else
    echo "Error: no compose file found in $(pwd)"
    exit 1
fi

echo "Using compose file: ${COMPOSE_FILE}"

docker compose -f "${COMPOSE_FILE}" pull
docker compose -f "${COMPOSE_FILE}" up -d --remove-orphans

echo "[$(date '+%F %T')] Update finished"
EOF

    as_root chmod +x /usr/local/bin/update-compose
}

verify_install() {
    if (( DRY_RUN )); then
        log "would verify docker is available"
        return
    fi

    command_exists docker || die "docker was not found after installation"
    docker --version

    if (( INSTALL_UPDATE_COMPOSE )); then
        [[ -x /usr/local/bin/update-compose ]] || die "update-compose was not installed"
        log "update-compose installed"
    fi
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --with-update-compose)
                INSTALL_UPDATE_COMPOSE=1
                ;;
            --docker-dir)
                shift
                [[ $# -gt 0 ]] || die "--docker-dir requires a value"
                DOCKER_DIR="$1"
                ;;
            --docker-dir=*)
                DOCKER_DIR="${1#*=}"
                ;;
            --user)
                shift
                [[ $# -gt 0 ]] || die "--user requires a value"
                TARGET_USER="$1"
                ;;
            --user=*)
                TARGET_USER="${1#*=}"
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
    require_root_path
    check_target_system
    validate_user

    create_docker_dir
    install_docker
    add_user_to_docker_group

    if (( INSTALL_UPDATE_COMPOSE )); then
        install_update_compose
    fi

    verify_install
    log "Docker setup complete"
}

main "$@"
