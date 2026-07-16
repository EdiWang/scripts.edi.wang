#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
NODE_MAJOR="24"
DRY_RUN=0
KEYRING_DIR="/usr/share/keyrings"
KEYRING_FILE="${KEYRING_DIR}/nodesource.gpg"
SOURCES_FILE="/etc/apt/sources.list.d/nodesource.sources"
LEGACY_SOURCES_FILE="/etc/apt/sources.list.d/nodesource.list"
NODEJS_PREFERENCES_FILE="/etc/apt/preferences.d/nodejs"
NSOLID_PREFERENCES_FILE="/etc/apt/preferences.d/nsolid"
TEMP_DIR=""

usage() {
    cat <<'EOF'
Install Node.js from the NodeSource APT repository on Ubuntu or Debian.

Usage:
  sudo bash setup-nodejs.sh [options]

Options:
  --node-major <version>   Node.js major version to install; default is 24.
  --dry-run                Print the planned actions without changing the system.
  -h, --help               Show this help text.

Examples:
  curl -fsSL https://scripts.edi.wang/setup-nodejs.sh | sudo bash
  curl -fsSL https://scripts.edi.wang/setup-nodejs.sh | sudo bash -s -- --node-major 22
  curl -fsSL https://scripts.edi.wang/setup-nodejs.sh | bash -s -- --dry-run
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

cleanup() {
    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
        rm -rf "$TEMP_DIR"
    fi
}

require_supported_system() {
    if [[ ! -f /etc/debian_version ]]; then
        if (( DRY_RUN )); then
            warn "this script requires an Ubuntu or Debian system; continuing because --dry-run is set"
            return
        fi

        die "this script requires an Ubuntu or Debian system"
    fi

    command_exists apt-get || die "apt-get is required"

    if (( EUID != 0 )) && ! command_exists sudo; then
        die "run as root or install sudo"
    fi

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release

        case "${ID:-}" in
            ubuntu)
                if [[ -n "${VERSION_ID:-}" ]] && dpkg --compare-versions "$VERSION_ID" lt 20.04; then
                    warn "NodeSource lists Ubuntu 20.04 or newer for Node.js ${NODE_MAJOR}.x; detected Ubuntu $VERSION_ID"
                fi
                ;;
            debian)
                if [[ -n "${VERSION_ID:-}" ]] && dpkg --compare-versions "$VERSION_ID" lt 10; then
                    warn "NodeSource lists Debian 10 or newer for Node.js ${NODE_MAJOR}.x; detected Debian $VERSION_ID"
                fi
                ;;
            *)
                warn "NodeSource documents Ubuntu and Debian; detected ID=${ID:-unknown}"
                ;;
        esac
    fi
}

validate_node_major() {
    if [[ ! "$NODE_MAJOR" =~ ^[0-9]+$ ]] || (( 10#$NODE_MAJOR < 1 )); then
        die "--node-major must be a positive integer"
    fi

    NODE_MAJOR=$((10#$NODE_MAJOR))
}

install_prerequisites() {
    log "installing APT prerequisites"
    as_root apt-get update
    as_root apt-get install -y ca-certificates curl gnupg
}

detect_architecture() {
    local architecture

    if (( DRY_RUN )) && ! command_exists dpkg; then
        printf 'amd64\n'
        return
    fi

    command_exists dpkg || die "dpkg is required"
    architecture="$(dpkg --print-architecture)"

    case "$architecture" in
        amd64|arm64)
            printf '%s\n' "$architecture"
            ;;
        *)
            die "unsupported architecture: $architecture; NodeSource supports amd64 and arm64"
            ;;
    esac
}

configure_repository() {
    local architecture
    local source_file
    local nodejs_preferences
    local nsolid_preferences

    architecture="$(detect_architecture)"
    log "configuring the NodeSource Node.js ${NODE_MAJOR}.x repository for $architecture"

    if (( DRY_RUN )); then
        log "would download and install the NodeSource signing key to $KEYRING_FILE"
        log "would write the repository definition to $SOURCES_FILE"
        log "would pin NodeSource nodejs and nsolid packages at priority 600"
        if [[ -f "$LEGACY_SOURCES_FILE" ]]; then
            print_command rm -f "$LEGACY_SOURCES_FILE"
        fi
        return
    fi

    command_exists curl || die "curl was not found after installing prerequisites"
    command_exists gpg || die "gpg was not found after installing prerequisites"

    TEMP_DIR="$(mktemp -d)"
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
        -o "$TEMP_DIR/nodesource-repo.gpg.key"
    gpg --batch --yes --dearmor \
        --output "$TEMP_DIR/nodesource.gpg" \
        "$TEMP_DIR/nodesource-repo.gpg.key"

    source_file="$TEMP_DIR/nodesource.sources"
    printf '%s\n' \
        'Types: deb' \
        "URIs: https://deb.nodesource.com/node_${NODE_MAJOR}.x" \
        'Suites: nodistro' \
        'Components: main' \
        "Architectures: $architecture" \
        "Signed-By: $KEYRING_FILE" > "$source_file"

    nodejs_preferences="$TEMP_DIR/nodejs"
    printf '%s\n' \
        'Package: nodejs' \
        'Pin: origin deb.nodesource.com' \
        'Pin-Priority: 600' > "$nodejs_preferences"

    nsolid_preferences="$TEMP_DIR/nsolid"
    printf '%s\n' \
        'Package: nsolid' \
        'Pin: origin deb.nodesource.com' \
        'Pin-Priority: 600' > "$nsolid_preferences"

    as_root install -d -m 0755 "$KEYRING_DIR" /etc/apt/sources.list.d /etc/apt/preferences.d
    as_root install -m 0644 "$TEMP_DIR/nodesource.gpg" "$KEYRING_FILE"
    as_root install -m 0644 "$source_file" "$SOURCES_FILE"
    as_root install -m 0644 "$nodejs_preferences" "$NODEJS_PREFERENCES_FILE"
    as_root install -m 0644 "$nsolid_preferences" "$NSOLID_PREFERENCES_FILE"

    if [[ -f "$LEGACY_SOURCES_FILE" ]]; then
        as_root rm -f "$LEGACY_SOURCES_FILE"
    fi
}

install_nodejs() {
    log "installing Node.js ${NODE_MAJOR}.x"
    as_root apt-get update
    as_root apt-get install -y nodejs
}

verify_installation() {
    local installed_version
    local installed_major

    if (( DRY_RUN )); then
        log "would verify the installed node and npm commands"
        return
    fi

    command_exists node || die "node was not found after installation"
    command_exists npm || die "npm was not found after installation"

    installed_version="$(node --version)"
    installed_major="${installed_version#v}"
    installed_major="${installed_major%%.*}"

    node --version
    npm --version

    if [[ "$installed_major" != "$NODE_MAJOR" ]]; then
        warn "requested Node.js ${NODE_MAJOR}.x but $installed_version is active; check package holds and PATH ordering"
    fi
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --node-major)
                shift
                [[ $# -gt 0 ]] || die "--node-major requires a value"
                NODE_MAJOR="$1"
                ;;
            --node-major=*)
                NODE_MAJOR="${1#*=}"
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
    validate_node_major
    require_supported_system
    trap cleanup EXIT

    install_prerequisites
    configure_repository
    install_nodejs
    verify_installation

    log "Node.js setup complete"
}

main "$@"
