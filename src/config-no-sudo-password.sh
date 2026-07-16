#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_NAME="$(basename "$0")"
TARGET_USER="${SUDO_USER:-${USER:-}}"
TARGET_GROUP=""
COMMANDS="ALL"
FILE_NAME=""
DRY_RUN=0
SUDOERS_DIR="/etc/sudoers.d"
VISUDO_BIN="visudo"

usage() {
    cat <<'EOF'
Configure passwordless sudo with a dedicated sudoers.d file.

Usage:
  sudo bash config-no-sudo-password.sh [options]

Options:
  --user <name>       User to configure; default is the sudo caller or current user.
  --group <name>      Group to configure instead of a single user.
  --commands <list>   Comma-separated command paths to allow without a password; default is ALL.
  --file-name <name>  File name under /etc/sudoers.d; default is the user or group name.
  --dry-run           Print the planned actions without changing the system.
  -h, --help          Show this help text.

Examples:
  sudo bash config-no-sudo-password.sh
  sudo bash config-no-sudo-password.sh --user edi
  sudo bash config-no-sudo-password.sh --user edi --commands /usr/bin/apt,/usr/bin/apt-get,/usr/bin/systemctl
  sudo bash config-no-sudo-password.sh --dry-run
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

    if [[ -x "/usr/sbin/$command_name" ]]; then
        printf '/usr/sbin/%s\n' "$command_name"
        return
    fi

    if [[ -x "/sbin/$command_name" ]]; then
        printf '/sbin/%s\n' "$command_name"
        return
    fi

    if (( DRY_RUN )); then
        printf '%s\n' "$command_name"
        return
    fi

    die "$command_name is required"
}

trim() {
    local value="$1"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    printf '%s\n' "$value"
}

require_root_path() {
    if (( DRY_RUN )); then
        return
    fi

    if (( EUID != 0 )) && ! command_exists sudo; then
        die "run as root or install sudo"
    fi
}

validate_identity_name() {
    local kind="$1"
    local value="$2"

    [[ -n "$value" ]] || die "$kind name cannot be empty"

    if [[ ! "$value" =~ ^[A-Za-z_][A-Za-z0-9_.-]*[$]?$ ]]; then
        die "$kind name contains unsupported characters: $value"
    fi
}

validate_file_name() {
    [[ -n "$FILE_NAME" ]] || die "--file-name cannot be empty"

    if [[ "$FILE_NAME" == "." || "$FILE_NAME" == ".." || "$FILE_NAME" == *"/"* ]]; then
        die "--file-name must be a file name, not a path"
    fi

    if [[ ! "$FILE_NAME" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        die "--file-name contains unsupported characters: $FILE_NAME"
    fi
}

validate_commands() {
    local item
    local trimmed
    local -a command_items=()

    [[ -n "$COMMANDS" ]] || die "--commands cannot be empty"

    if [[ "$COMMANDS" == "ALL" ]]; then
        return
    fi

    IFS=',' read -r -a command_items <<< "$COMMANDS"
    (( ${#command_items[@]} > 0 )) || die "--commands must contain at least one command path"

    COMMANDS=""
    for item in "${command_items[@]}"; do
        trimmed="$(trim "$item")"
        [[ -n "$trimmed" ]] || die "--commands contains an empty item"
        [[ "$trimmed" == /* ]] || die "--commands entries must be absolute paths: $trimmed"
        [[ "$trimmed" != *$'\n'* ]] || die "--commands entries cannot contain newlines"

        if [[ -n "$COMMANDS" ]]; then
            COMMANDS+=", "
        fi
        COMMANDS+="$trimmed"
    done
}

validate_target_exists() {
    if (( DRY_RUN )); then
        if [[ -n "$TARGET_GROUP" ]]; then
            log "would configure passwordless sudo for group $TARGET_GROUP"
        else
            log "would configure passwordless sudo for user $TARGET_USER"
        fi
        return
    fi

    if [[ -n "$TARGET_GROUP" ]]; then
        getent group "$TARGET_GROUP" >/dev/null 2>&1 || die "group not found: $TARGET_GROUP"
    else
        id "$TARGET_USER" >/dev/null 2>&1 || die "user not found: $TARGET_USER"
    fi
}

build_sudoers_line() {
    if [[ -n "$TARGET_GROUP" ]]; then
        printf '%%%s ALL=(ALL:ALL) NOPASSWD: %s\n' "$TARGET_GROUP" "$COMMANDS"
    else
        printf '%s ALL=(ALL:ALL) NOPASSWD: %s\n' "$TARGET_USER" "$COMMANDS"
    fi
}

write_sudoers_file() {
    local target_file
    local temp_file
    local sudoers_line

    target_file="${SUDOERS_DIR}/${FILE_NAME}"
    sudoers_line="$(build_sudoers_line)"

    if (( DRY_RUN )); then
        log "would write $target_file"
        printf '%s\n' "$sudoers_line"
        log "would set permissions to 0440"
        log "would validate with: $VISUDO_BIN -cf $target_file"
        return
    fi

    temp_file="$(mktemp)"
    printf '%s\n' "$sudoers_line" > "$temp_file"

    "$VISUDO_BIN" -cf "$temp_file" >/dev/null || {
        rm -f "$temp_file"
        die "generated sudoers rule failed validation"
    }

    as_root install -d -m 0755 "$SUDOERS_DIR"
    as_root install -m 0440 "$temp_file" "$target_file"
    rm -f "$temp_file"

    as_root "$VISUDO_BIN" -cf "$target_file" >/dev/null
    log "passwordless sudo rule installed at $target_file"
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --user)
                shift
                [[ $# -gt 0 ]] || die "--user requires a value"
                TARGET_USER="$1"
                TARGET_GROUP=""
                ;;
            --user=*)
                TARGET_USER="${1#*=}"
                TARGET_GROUP=""
                ;;
            --group)
                shift
                [[ $# -gt 0 ]] || die "--group requires a value"
                TARGET_GROUP="$1"
                ;;
            --group=*)
                TARGET_GROUP="${1#*=}"
                ;;
            --commands)
                shift
                [[ $# -gt 0 ]] || die "--commands requires a value"
                COMMANDS="$1"
                ;;
            --commands=*)
                COMMANDS="${1#*=}"
                ;;
            --file-name)
                shift
                [[ $# -gt 0 ]] || die "--file-name requires a value"
                FILE_NAME="$1"
                ;;
            --file-name=*)
                FILE_NAME="${1#*=}"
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

    if [[ -n "$TARGET_GROUP" ]]; then
        validate_identity_name "group" "$TARGET_GROUP"
        FILE_NAME="${FILE_NAME:-${TARGET_GROUP}-nopasswd}"
    else
        validate_identity_name "user" "$TARGET_USER"
        FILE_NAME="${FILE_NAME:-$TARGET_USER}"
    fi

    validate_file_name
    validate_commands
    validate_target_exists
    VISUDO_BIN="$(resolve_command visudo)"

    write_sudoers_file
    warn "NOPASSWD grants root-equivalent access to anyone who can use this account"
}

main "$@"
