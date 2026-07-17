#!/usr/bin/env bash
# Keep this script with LF line endings for Linux hosts.
set -Eeuo pipefail

SCRIPT_NAME="$(basename "${BASH_SOURCE[0]:-$0}")"
DISK=""
MOUNT_POINT="/data"
FS_LABEL=""
YES=0
DRY_RUN=0
POSITIONAL=()

usage() {
    cat <<'EOF'
Initialize and mount a new empty Azure Linux data disk.

Usage:
  sudo bash setup-azure-data-disk.sh [options]
  sudo bash setup-azure-data-disk.sh <disk> [mount_point]

Options:
  --disk <path>          Target data disk. If omitted, auto-detects one empty Azure data disk.
  --mount-point <path>   Mount directory; default is /data.
  --label <name>         ext4 filesystem label; default is based on the mount point.
  -y, --yes              Run without the interactive confirmation prompt.
  --dry-run              Print the planned actions without changing the system.
  -h, --help             Show this help text.

Examples:
  curl -fsSL https://scripts.edi.wang/setup-azure-data-disk.sh | sudo bash
  curl -fsSL https://scripts.edi.wang/setup-azure-data-disk.sh | sudo bash -s -- --mount-point /data
  curl -fsSL https://scripts.edi.wang/setup-azure-data-disk.sh | sudo bash -s -- --disk /dev/disk/azure/scsi1/lun0 --mount-point /data
  curl -fsSL https://scripts.edi.wang/setup-azure-data-disk.sh | bash -s -- --dry-run

Warning:
  This script creates a GPT partition table and formats the target disk as ext4.
  All data on the target disk will be destroyed.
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

run() {
    if (( DRY_RUN )); then
        print_command "$@"
        return 0
    fi

    "$@"
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

require_commands() {
    local required_cmds=(
        awk
        basename
        blkid
        chown
        cp
        cut
        date
        df
        find
        findmnt
        grep
        id
        lsblk
        mkdir
        mkfs.ext4
        mount
        partprobe
        parted
        readlink
        sed
        sleep
        sort
        udevadm
        umount
        wipefs
    )
    local cmd

    for cmd in "${required_cmds[@]}"; do
        if ! command_exists "$cmd"; then
            die "required command not found: $cmd. On Ubuntu/Debian, try: sudo apt update && sudo apt install -y parted e2fsprogs util-linux coreutils"
        fi
    done
}

require_root() {
    if (( EUID == 0 )); then
        return
    fi

    if (( DRY_RUN )); then
        warn "running --dry-run without root; device visibility may be incomplete"
        return
    fi

    die "please run this script with sudo or as root"
}

validate_mount_point() {
    [[ -n "$MOUNT_POINT" ]] || die "--mount-point cannot be empty"
    [[ "$MOUNT_POINT" == /* ]] || die "--mount-point must be an absolute path"
    [[ "$MOUNT_POINT" != "/" ]] || die "--mount-point cannot be /"

    if [[ "$MOUNT_POINT" =~ [[:space:]] ]]; then
        die "--mount-point cannot contain whitespace because it will be written to /etc/fstab"
    fi
}

resolve_parent_disk() {
    local device="$1"
    local real_device
    local device_type
    local parent_name

    [[ -e "$device" ]] || return 1
    real_device="$(readlink -f "$device")"
    [[ -b "$real_device" ]] || return 1

    while true; do
        device_type="$(lsblk -ndo TYPE "$real_device" 2>/dev/null | head -n1 || true)"
        if [[ "$device_type" == "disk" ]]; then
            printf '%s\n' "$real_device"
            return 0
        fi

        parent_name="$(lsblk -ndo PKNAME "$real_device" 2>/dev/null | head -n1 || true)"
        [[ -n "$parent_name" ]] || return 1
        real_device="/dev/$parent_name"
    done
}

detect_root_disk() {
    local root_source

    root_source="$(findmnt -no SOURCE / 2>/dev/null || true)"
    [[ -n "$root_source" ]] || return 1
    resolve_parent_disk "$root_source"
}

is_os_disk() {
    local disk="$1"
    local root_disk

    root_disk="$(detect_root_disk 2>/dev/null || true)"
    [[ -n "$root_disk" ]] && [[ "$(readlink -f "$disk")" == "$(readlink -f "$root_disk")" ]]
}

partition_count() {
    local disk="$1"

    lsblk -nrpo TYPE "$disk" | awk '$1=="part"{count++} END{print count+0}'
}

disk_has_mounts() {
    local disk="$1"

    lsblk -nrpo MOUNTPOINTS "$disk" | grep -q '[^[:space:]]'
}

disk_has_signatures() {
    local disk="$1"

    [[ -n "$(wipefs --no-act "$disk" 2>/dev/null | sed '/^[[:space:]]*$/d')" ]]
}

is_empty_data_disk_candidate() {
    local disk="$1"
    local disk_type

    [[ -b "$disk" ]] || return 1
    disk_type="$(lsblk -ndo TYPE "$disk" 2>/dev/null | head -n1 || true)"
    [[ "$disk_type" == "disk" ]] || return 1
    ! is_os_disk "$disk" || return 1
    [[ "$(partition_count "$disk")" -eq 0 ]] || return 1
    ! disk_has_mounts "$disk" || return 1
    ! disk_has_signatures "$disk" || return 1
}

list_azure_disk_links() {
    local path
    local real_path
    local link_dirs=(
        /dev/disk/azure/scsi1
        /dev/disk/azure/data/by-lun
    )
    local dir

    shopt -s nullglob
    for dir in "${link_dirs[@]}"; do
        for path in "$dir"/*; do
            [[ -e "$path" ]] || continue
            [[ "$path" == *-part* ]] && continue
            real_path="$(readlink -f "$path" 2>/dev/null || true)"
            [[ -n "$real_path" && -b "$real_path" ]] || continue
            [[ "$(lsblk -ndo TYPE "$real_path" 2>/dev/null | head -n1 || true)" == "disk" ]] || continue
            printf '%s|%s\n' "$real_path" "$path"
        done
    done
    shopt -u nullglob
}

list_all_disks() {
    lsblk -dnrpo NAME,TYPE | awk '$2=="disk"{print $1 "|" $1}'
}

show_disk_list() {
    lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS
}

select_auto_disk() {
    local rows=()
    local candidates=()
    local source_label="Azure data disk symlinks"
    local row
    local real_disk
    local display_path

    while IFS= read -r row; do
        [[ -n "$row" ]] && rows+=("$row")
    done < <(list_azure_disk_links | sort -t '|' -k1,1 -u)

    if [[ "${#rows[@]}" -eq 0 ]]; then
        source_label="all block disks"
        while IFS= read -r row; do
            [[ -n "$row" ]] && rows+=("$row")
        done < <(list_all_disks | sort -t '|' -k1,1 -u)
    fi

    for row in "${rows[@]}"; do
        real_disk="${row%%|*}"
        display_path="${row#*|}"
        if is_empty_data_disk_candidate "$real_disk"; then
            candidates+=("$real_disk|$display_path")
        fi
    done

    case "${#candidates[@]}" in
        0)
            warn "could not auto-detect exactly one new empty data disk from $source_label"
            echo >&2
            echo "Current disk layout:" >&2
            show_disk_list >&2
            echo >&2
            die "specify the target explicitly with --disk /dev/disk/azure/scsi1/lun0 or --disk /dev/disk/azure/data/by-lun/0"
            ;;
        1)
            real_disk="${candidates[0]%%|*}"
            display_path="${candidates[0]#*|}"
            printf '[%s] auto-selected empty data disk: %s -> %s\n' "$SCRIPT_NAME" "$display_path" "$real_disk" >&2
            printf '%s\n' "$real_disk"
            ;;
        *)
            warn "multiple empty data disk candidates were found; refusing to guess"
            for row in "${candidates[@]}"; do
                real_disk="${row%%|*}"
                display_path="${row#*|}"
                printf '  %s -> %s\n' "$display_path" "$real_disk" >&2
            done
            die "rerun with --disk <path>"
            ;;
    esac
}

resolve_target_disk() {
    local input_disk="$1"
    local real_disk
    local disk_type

    [[ -e "$input_disk" ]] || die "device does not exist: $input_disk"
    real_disk="$(readlink -f "$input_disk")"
    [[ -b "$real_disk" ]] || die "not a block device: $input_disk"

    disk_type="$(lsblk -ndo TYPE "$real_disk" 2>/dev/null | head -n1 || true)"
    [[ "$disk_type" == "disk" ]] || die "target is not a whole disk: $input_disk resolves to $real_disk, type=$disk_type"

    printf '%s\n' "$real_disk"
}

validate_target_disk() {
    local disk="$1"
    local part_count
    local signature_info

    if is_os_disk "$disk"; then
        die "target disk appears to be the OS disk: $disk"
    fi

    if disk_has_mounts "$disk"; then
        echo "Current target disk layout:"
        lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$disk"
        die "target disk already has mounted filesystems"
    fi

    part_count="$(partition_count "$disk")"
    if [[ "$part_count" -gt 0 ]]; then
        echo "Current target disk layout:"
        lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$disk"
        die "target disk already has partitions; refusing to destroy existing data"
    fi

    signature_info="$(wipefs --no-act "$disk" | sed '/^[[:space:]]*$/d' || true)"
    if [[ -n "$signature_info" ]]; then
        echo "Existing signatures detected:"
        echo "$signature_info"
        die "target disk is not empty; inspect it manually before erasing it"
    fi
}

validate_mount_target() {
    if findmnt --mountpoint "$MOUNT_POINT" >/dev/null 2>&1; then
        findmnt --mountpoint "$MOUNT_POINT"
        die "mount point is already mounted: $MOUNT_POINT"
    fi

    if [[ -d "$MOUNT_POINT" ]] && [[ -n "$(find "$MOUNT_POINT" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
        die "mount point already exists and is not empty: $MOUNT_POINT"
    fi

    if awk -v mp="$MOUNT_POINT" '$1 !~ /^#/ && $2 == mp { found=1 } END { exit found ? 0 : 1 }' /etc/fstab; then
        die "/etc/fstab already contains an entry for mount point: $MOUNT_POINT"
    fi
}

default_label() {
    local label

    label="$(basename "$MOUNT_POINT" | sed 's/[^A-Za-z0-9_-]//g' | cut -c1-16)"
    if [[ -z "$label" ]]; then
        label="data"
    fi

    printf '%s\n' "$label"
}

validate_label() {
    if [[ -z "$FS_LABEL" ]]; then
        FS_LABEL="$(default_label)"
    fi

    FS_LABEL="$(printf '%s' "$FS_LABEL" | sed 's/[^A-Za-z0-9_-]//g' | cut -c1-16)"
    [[ -n "$FS_LABEL" ]] || die "--label must contain at least one ASCII letter, number, underscore, or hyphen"
}

confirm_or_exit() {
    local real_disk="$1"
    local confirm

    echo "Target disk: $real_disk"
    echo "Mount point: $MOUNT_POINT"
    echo "Filesystem: ext4"
    echo "Filesystem label: $FS_LABEL"
    echo
    echo "Current disk layout:"
    show_disk_list
    echo

    if (( DRY_RUN )); then
        echo "The following operations would be performed:"
    else
        echo "The following operations will be performed:"
    fi

    echo "  1. Create a GPT partition table on: $real_disk"
    echo "  2. Create one partition using the entire disk"
    echo "  3. Format the partition as ext4"
    echo "  4. Mount it to: $MOUNT_POINT"
    echo "  5. Add a UUID-based entry to /etc/fstab with nofail"
    echo

    if (( DRY_RUN )); then
        return
    fi

    if (( YES )); then
        return
    fi

    read -r -p "To continue, type YES: " confirm
    if [[ "$confirm" != "YES" ]]; then
        die "cancelled"
    fi
}

find_new_partition() {
    local disk="$1"
    local part=""
    local attempt

    for attempt in {1..10}; do
        part="$(lsblk -nrpo NAME,TYPE "$disk" | awk '$2=="part"{print $1; exit}')"
        if [[ -n "$part" ]]; then
            printf '%s\n' "$part"
            return 0
        fi
        sleep 1
    done

    return 1
}

set_mount_owner() {
    local target_user="${SUDO_USER:-}"
    local target_group

    [[ -n "$target_user" && "$target_user" != "root" ]] || return 0
    target_group="$(id -gn "$target_user" 2>/dev/null || true)"
    [[ -n "$target_group" ]] || return 0

    log "setting owner of $MOUNT_POINT to $target_user:$target_group"
    chown "$target_user:$target_group" "$MOUNT_POINT"
}

initialize_disk() {
    local disk="$1"
    local part
    local uuid
    local fstab_backup

    log "creating GPT partition table"
    run parted -s "$disk" mklabel gpt

    log "creating primary ext4 partition"
    run parted -s "$disk" mkpart primary ext4 0% 100%

    log "reloading partition table"
    run partprobe "$disk"
    run udevadm settle

    part="$(find_new_partition "$disk")" || die "failed to find the newly created partition"
    log "new partition: $part"

    log "formatting $part as ext4 with label: $FS_LABEL"
    run mkfs.ext4 -F -L "$FS_LABEL" "$part"

    log "creating mount directory: $MOUNT_POINT"
    run mkdir -p "$MOUNT_POINT"

    log "mounting $part to $MOUNT_POINT"
    run mount "$part" "$MOUNT_POINT"

    set_mount_owner

    uuid="$(blkid -s UUID -o value "$part")"
    [[ -n "$uuid" ]] || die "failed to read partition UUID"
    log "partition UUID: $uuid"

    fstab_backup="/etc/fstab.bak.$(date +%Y%m%d-%H%M%S)"
    log "backing up /etc/fstab to $fstab_backup"
    run cp /etc/fstab "$fstab_backup"

    log "writing /etc/fstab entry"
    if (( DRY_RUN )); then
        printf '[dry-run] append to /etc/fstab: UUID=%s %s ext4 defaults,nofail 0 2\n' "$uuid" "$MOUNT_POINT"
    else
        printf 'UUID=%s %s ext4 defaults,nofail 0 2\n' "$uuid" "$MOUNT_POINT" >> /etc/fstab
    fi

    log "verifying /etc/fstab"
    if ! findmnt --verify; then
        warn "findmnt --verify reported an issue; continuing to test the new mount entry directly"
    fi

    log "testing fstab mount entry"
    run umount "$MOUNT_POINT"
    run mount "$MOUNT_POINT"

    echo
    echo "Done. Current mount status:"
    df -H "$MOUNT_POINT"
    echo
    findmnt "$MOUNT_POINT"
    echo
    echo "Disk layout:"
    lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS "$disk"
}

parse_args() {
    while (( $# )); do
        case "$1" in
            --disk)
                shift
                [[ $# -gt 0 ]] || die "--disk requires a value"
                DISK="$1"
                ;;
            --disk=*)
                DISK="${1#*=}"
                ;;
            --mount-point)
                shift
                [[ $# -gt 0 ]] || die "--mount-point requires a value"
                MOUNT_POINT="$1"
                ;;
            --mount-point=*)
                MOUNT_POINT="${1#*=}"
                ;;
            --label)
                shift
                [[ $# -gt 0 ]] || die "--label requires a value"
                FS_LABEL="$1"
                ;;
            --label=*)
                FS_LABEL="${1#*=}"
                ;;
            -y|--yes)
                YES=1
                ;;
            --dry-run)
                DRY_RUN=1
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            -*)
                die "unknown option: $1"
                ;;
            *)
                POSITIONAL+=("$1")
                ;;
        esac
        shift
    done

    if [[ "${#POSITIONAL[@]}" -gt 0 ]]; then
        [[ -z "$DISK" ]] || die "disk was provided both with --disk and as a positional argument"
        DISK="${POSITIONAL[0]}"
    fi

    if [[ "${#POSITIONAL[@]}" -gt 1 ]]; then
        MOUNT_POINT="${POSITIONAL[1]}"
    fi

    if [[ "${#POSITIONAL[@]}" -gt 2 ]]; then
        die "too many positional arguments"
    fi
}

main() {
    local real_disk

    parse_args "$@"
    require_commands
    require_root
    validate_mount_point
    validate_label

    if [[ -z "$DISK" ]]; then
        real_disk="$(select_auto_disk)"
    else
        real_disk="$(resolve_target_disk "$DISK")"
    fi

    validate_target_disk "$real_disk"
    validate_mount_target
    confirm_or_exit "$real_disk"

    if (( DRY_RUN )); then
        log "dry run complete; no changes were made"
        exit 0
    fi

    initialize_disk "$real_disk"
}

main "$@"
