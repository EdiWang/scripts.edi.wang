#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
DOMAIN=""
UPSTREAM=""
EMAIL=""
OPEN_FIREWALL=0
FORCE=0
DRY_RUN=0
CONFIG_FILE="/etc/caddy/Caddyfile"
KEYRING_DIR="/usr/share/keyrings"
CADDY_KEYRING_FILE="${KEYRING_DIR}/caddy-stable-archive-keyring.gpg"
CADDY_SOURCES_FILE="/etc/apt/sources.list.d/caddy-stable.list"
TEMP_DIR=""
BACKUP_FILE=""
BEGIN_MARKER=""
END_MARKER=""

usage() {
    cat <<'EOF'
Install the latest stable Caddy package and configure a reverse proxy site.

Usage:
  sudo bash setup-caddy-reverse-proxy.sh --domain <domain> --upstream <url> [options]

Options:
  --domain <domain>       Public site address to configure, for example example.com.
  --upstream <url>        Backend target, for example http://127.0.0.1:5000.
  --email <address>       Optional ACME account email for this site.
  --open-firewall         Open 80/tcp and 443/tcp when ufw or firewalld is active.
  --force                 Replace an existing managed block for the same domain.
  --dry-run               Print the planned actions without changing the system.
  -h, --help              Show this help text.

Examples:
  curl -fsSL https://scripts.edi.wang/setup-caddy-reverse-proxy.sh | sudo bash -s -- --domain example.com --upstream http://127.0.0.1:5000
  curl -fsSL https://scripts.edi.wang/setup-caddy-reverse-proxy.sh | sudo bash -s -- --domain example.com --upstream http://127.0.0.1:5000 --open-firewall
  curl -fsSL https://scripts.edi.wang/setup-caddy-reverse-proxy.sh | sudo bash -s -- --domain example.com --upstream http://127.0.0.1:5000 --dry-run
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
            warn "this script requires an Ubuntu, Debian, or Raspbian system; continuing because --dry-run is set"
            return
        fi

        die "this script requires an Ubuntu, Debian, or Raspbian system"
    fi

    command_exists apt-get || die "apt-get is required"

    if (( EUID != 0 )) && ! command_exists sudo; then
        die "run as root or install sudo"
    fi

    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release

        case "${ID:-}" in
            ubuntu|debian|raspbian)
                ;;
            *)
                warn "Caddy's Debian package repository is documented for Debian-like systems; detected ID=${ID:-unknown}"
                ;;
        esac
    fi
}

contains_unsafe_caddy_chars() {
    [[ "$1" =~ [[:space:]\{\}\"\'\`] ]]
}

validate_site_address() {
    [[ -n "$DOMAIN" ]] || die "--domain is required"
    contains_unsafe_caddy_chars "$DOMAIN" && die "--domain must not contain whitespace, braces, or quotes"

    if [[ "$DOMAIN" == *"/"* && ! "$DOMAIN" =~ ^https?://[^/]+$ ]]; then
        die "--domain must be a Caddy site address such as example.com, https://example.com, or :8080"
    fi
}

validate_upstream() {
    [[ -n "$UPSTREAM" ]] || die "--upstream is required"
    contains_unsafe_caddy_chars "$UPSTREAM" && die "--upstream must not contain whitespace, braces, or quotes"

    if [[ "$UPSTREAM" != *":"* ]]; then
        die "--upstream should include a scheme and port, for example http://127.0.0.1:5000"
    fi
}

validate_email() {
    if [[ -z "$EMAIL" ]]; then
        return
    fi

    contains_unsafe_caddy_chars "$EMAIL" && die "--email must not contain whitespace, braces, or quotes"
    [[ "$EMAIL" == *@*.* ]] || die "--email must look like an email address"
}

set_markers() {
    BEGIN_MARKER="# scripts.edi.wang managed caddy reverse proxy: ${DOMAIN}"
    END_MARKER="# end scripts.edi.wang managed caddy reverse proxy: ${DOMAIN}"
}

install_prerequisites() {
    log "installing APT prerequisites"
    as_root apt-get update
    as_root apt-get install -y debian-keyring debian-archive-keyring apt-transport-https ca-certificates curl gnupg
}

configure_caddy_repository() {
    log "configuring the official Caddy stable APT repository"

    if (( DRY_RUN )); then
        log "would download the Caddy stable signing key to $CADDY_KEYRING_FILE"
        log "would write the Caddy stable repository definition to $CADDY_SOURCES_FILE"
        return
    fi

    command_exists curl || die "curl was not found after installing prerequisites"
    command_exists gpg || die "gpg was not found after installing prerequisites"

    TEMP_DIR="$(mktemp -d)"
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
        -o "$TEMP_DIR/caddy-stable.gpg.key"
    gpg --batch --yes --dearmor \
        --output "$TEMP_DIR/caddy-stable-archive-keyring.gpg" \
        "$TEMP_DIR/caddy-stable.gpg.key"
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
        -o "$TEMP_DIR/caddy-stable.list"

    as_root install -d -m 0755 "$KEYRING_DIR" /etc/apt/sources.list.d
    as_root install -m 0644 "$TEMP_DIR/caddy-stable-archive-keyring.gpg" "$CADDY_KEYRING_FILE"
    as_root install -m 0644 "$TEMP_DIR/caddy-stable.list" "$CADDY_SOURCES_FILE"
    as_root chmod o+r "$CADDY_KEYRING_FILE" "$CADDY_SOURCES_FILE"
}

ensure_caddy_not_held() {
    if (( DRY_RUN )); then
        log "would verify the caddy package is not held"
        return
    fi

    if command_exists apt-mark && apt-mark showhold | grep -Fxq caddy; then
        die "the caddy package is held; unhold it before running so the latest stable package can be installed"
    fi
}

install_or_upgrade_caddy() {
    log "installing or upgrading Caddy to the latest stable APT candidate"
    as_root apt-get update
    ensure_caddy_not_held
    as_root apt-get install -y caddy
}

verify_latest_caddy() {
    local installed_version
    local candidate_version

    if (( DRY_RUN )); then
        log "would verify the installed Caddy version matches the latest APT candidate"
        return
    fi

    command_exists caddy || die "caddy was not found after installation"
    command_exists dpkg-query || die "dpkg-query is required"
    command_exists apt-cache || die "apt-cache is required"

    installed_version="$(dpkg-query -W -f='${Version}' caddy 2>/dev/null || true)"
    candidate_version="$(apt-cache policy caddy | awk '/Candidate:/ && !seen { print $2; seen = 1 }')"

    [[ -n "$installed_version" ]] || die "could not determine the installed Caddy package version"
    [[ -n "$candidate_version" && "$candidate_version" != "(none)" ]] || die "could not determine the Caddy APT candidate version"

    if [[ "$installed_version" != "$candidate_version" ]]; then
        die "installed Caddy version $installed_version does not match the latest APT candidate $candidate_version"
    fi

    caddy version
}

ensure_caddyfile() {
    if (( DRY_RUN )); then
        log "would ensure $CONFIG_FILE exists"
        return
    fi

    if [[ ! -f "$CONFIG_FILE" ]]; then
        as_root install -d -m 0755 "$(dirname "$CONFIG_FILE")"
        TEMP_DIR="${TEMP_DIR:-$(mktemp -d)}"
        printf '# Caddyfile managed by system package defaults and local scripts.\n' > "$TEMP_DIR/Caddyfile"
        as_root install -m 0644 "$TEMP_DIR/Caddyfile" "$CONFIG_FILE"
    fi
}

write_site_block() {
    printf '%s\n' "$BEGIN_MARKER"
    printf '%s {\n' "$DOMAIN"
    printf '\tencode zstd gzip\n'
    printf '\treverse_proxy %s\n' "$UPSTREAM"
    if [[ -n "$EMAIL" ]]; then
        printf '\ttls %s\n' "$EMAIL"
    fi
    printf '}\n'
    printf '%s\n' "$END_MARKER"
}

update_caddyfile() {
    local stripped_config
    local new_config
    local site_block
    local timestamp

    if (( DRY_RUN )); then
        log "would add this managed Caddyfile block to $CONFIG_FILE"
        write_site_block
        if (( FORCE )); then
            log "would replace an existing managed block for $DOMAIN if present"
        fi
        return
    fi

    [[ -f "$CONFIG_FILE" ]] || die "config file not found: $CONFIG_FILE"

    if grep -Fxq "$BEGIN_MARKER" "$CONFIG_FILE" && (( ! FORCE )); then
        die "a managed block for $DOMAIN already exists; rerun with --force to replace it"
    fi

    TEMP_DIR="${TEMP_DIR:-$(mktemp -d)}"
    stripped_config="$TEMP_DIR/Caddyfile.stripped"
    new_config="$TEMP_DIR/Caddyfile.new"
    site_block="$TEMP_DIR/Caddyfile.site"
    timestamp="$(date +%Y%m%d%H%M%S)"
    BACKUP_FILE="${CONFIG_FILE}.bak.${timestamp}"

    if ! awk -v begin="$BEGIN_MARKER" -v end="$END_MARKER" '
        $0 == begin { skip = 1; next }
        $0 == end { skip = 0; next }
        !skip { print }
        END {
            if (skip) {
                exit 2
            }
        }
    ' "$CONFIG_FILE" > "$stripped_config"; then
        die "existing managed block for $DOMAIN is missing its end marker"
    fi

    write_site_block > "$site_block"
    cp "$stripped_config" "$new_config"
    if [[ -s "$new_config" ]]; then
        printf '\n' >> "$new_config"
    fi
    cat "$site_block" >> "$new_config"

    as_root cp "$CONFIG_FILE" "$BACKUP_FILE"
    as_root install -m 0644 "$new_config" "$CONFIG_FILE"

    log "updated $CONFIG_FILE"
    log "backup saved to $BACKUP_FILE"
}

validate_caddyfile() {
    if (( DRY_RUN )); then
        log "would validate Caddy configuration with caddy validate"
        return
    fi

    as_root caddy validate --config "$CONFIG_FILE" --adapter caddyfile
}

restore_backup() {
    if [[ -n "$BACKUP_FILE" && -f "$BACKUP_FILE" ]]; then
        warn "restoring $CONFIG_FILE from $BACKUP_FILE"
        as_root install -m 0644 "$BACKUP_FILE" "$CONFIG_FILE"
    fi
}

reload_caddy() {
    if (( DRY_RUN )); then
        log "would enable and reload caddy.service"
        return
    fi

    command_exists systemctl || die "systemctl is required to reload the packaged Caddy service"

    if ! systemctl list-unit-files caddy.service --no-legend 2>/dev/null | grep -q '^caddy.service'; then
        die "caddy.service was not found"
    fi

    as_root systemctl enable caddy.service

    if systemctl is-active --quiet caddy.service; then
        as_root systemctl reload caddy.service
    else
        as_root systemctl restart caddy.service
    fi

    as_root systemctl is-active --quiet caddy.service
    log "caddy.service is active"
}

open_firewall_ports() {
    if (( ! OPEN_FIREWALL )); then
        return
    fi

    if (( DRY_RUN )); then
        log "would open 80/tcp and 443/tcp when ufw or firewalld is active"
        return
    fi

    if command_exists ufw && ufw status 2>/dev/null | grep -qi '^Status: active'; then
        log "opening 80/tcp and 443/tcp with ufw"
        as_root ufw allow 80/tcp
        as_root ufw allow 443/tcp
        return
    fi

    if command_exists firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
        log "opening http and https with firewalld"
        as_root firewall-cmd --permanent --add-service=http
        as_root firewall-cmd --permanent --add-service=https
        as_root firewall-cmd --reload
        return
    fi

    warn "--open-firewall was set, but no active ufw or firewalld service was detected"
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --domain)
                shift
                [[ $# -gt 0 ]] || die "--domain requires a value"
                DOMAIN="$1"
                ;;
            --domain=*)
                DOMAIN="${1#*=}"
                ;;
            --upstream)
                shift
                [[ $# -gt 0 ]] || die "--upstream requires a value"
                UPSTREAM="$1"
                ;;
            --upstream=*)
                UPSTREAM="${1#*=}"
                ;;
            --email)
                shift
                [[ $# -gt 0 ]] || die "--email requires a value"
                EMAIL="$1"
                ;;
            --email=*)
                EMAIL="${1#*=}"
                ;;
            --open-firewall)
                OPEN_FIREWALL=1
                ;;
            --force)
                FORCE=1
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
    validate_site_address
    validate_upstream
    validate_email
    set_markers
    require_supported_system
    trap cleanup EXIT

    install_prerequisites
    configure_caddy_repository
    install_or_upgrade_caddy
    verify_latest_caddy
    ensure_caddyfile
    update_caddyfile

    if ! validate_caddyfile; then
        restore_backup
        die "Caddy configuration validation failed"
    fi

    if ! reload_caddy; then
        restore_backup
        if [[ -n "$BACKUP_FILE" ]]; then
            validate_caddyfile || warn "restored Caddy configuration did not validate"
            reload_caddy || warn "could not reload Caddy after restoring backup"
        fi
        die "Caddy reload failed; backup was restored"
    fi

    open_firewall_ports

    log "Caddy reverse proxy configured for $DOMAIN -> $UPSTREAM"
    warn "ensure DNS points to this server and cloud security groups allow 80/tcp and 443/tcp"
}

main "$@"
