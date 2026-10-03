#!/usr/bin/env bash
#
# expand-root.sh
#
# Expand the Ubuntu root filesystem (/) to use all available disk space.
#
# Supported:
#   - LVM root filesystem with a single PV
#   - Normal root partition
#   - ext4
#   - XFS
#   - Single-device btrfs (including subvolume roots)
#   - SATA/SCSI disks (/dev/sda, /dev/vda, ...)
#   - NVMe disks (/dev/nvme0n1, ...)
#
# Intentionally NOT automatically supported:
#   - LUKS / dm-crypt
#   - mdraid
#   - Multi-PV LVM volume groups
#   - ZFS
#   - Complex storage layouts
#
# Usage:
#   sudo bash expand-root.sh
#
# Unattended:
#   sudo bash expand-root.sh --yes
#
# Dry run:
#   sudo bash expand-root.sh --dry-run
#

set -Eeuo pipefail

AUTO_YES=false
DRY_RUN=false

for arg in "$@"; do
    case "$arg" in
        -y|--yes)
            AUTO_YES=true
            ;;
        --dry-run)
            DRY_RUN=true
            ;;
        -h|--help)
            echo "Usage: sudo bash $0 [--yes] [--dry-run]"
            exit 0
            ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

log() {
    echo
    echo "==> $*"
}

die() {
    echo
    echo "ERROR: $*" >&2
    exit 1
}

run() {
    echo "+ $*"

    if [[ "$DRY_RUN" == true ]]; then
        return 0
    fi

    "$@"
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

trim() {
    xargs <<<"$*"
}

# ------------------------------------------------------------
# Root check
# ------------------------------------------------------------

if [[ $EUID -ne 0 ]]; then
    die "Please run this script as root, for example:
  sudo bash $0"
fi

require_command findmnt
require_command lsblk
require_command blockdev
require_command awk
require_command grep

ROOT_SRC="$(findmnt -n --nofsroot -o SOURCE /)"
ROOT_FS="$(findmnt -n -o FSTYPE /)"

[[ -n "$ROOT_SRC" ]] || die "Unable to determine the root device."
[[ -n "$ROOT_FS" ]] || die "Unable to determine the root filesystem."

# Resolve symlinks such as /dev/disk/by-uuid/...
if [[ -e "$ROOT_SRC" ]]; then
    ROOT_SRC="$(readlink -f "$ROOT_SRC")"
fi

[[ -b "$ROOT_SRC" ]] || die "Root source is not a block device: $ROOT_SRC"

# Reject unsupported layers anywhere below root, including encrypted LVM PVs.
while read -r layer; do
    case "$layer" in
        disk|part|lvm) ;;
        *) die "Unsupported storage layer below root: $layer" ;;
    esac
done <<<"$(lsblk -sn -o TYPE "$ROOT_SRC")"

log "Current root filesystem"

echo "Root device     : $ROOT_SRC"
echo "Filesystem      : $ROOT_FS"
echo
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS

echo
df -hT /

case "$ROOT_FS" in
    ext4)
        require_command resize2fs
        ;;
    xfs)
        require_command xfs_growfs
        ;;
    btrfs)
        require_command btrfs
        BTRFS_DEVICES="$(btrfs filesystem show --raw / | awk '/Total devices/ {print $3}')"
        [[ "$BTRFS_DEVICES" == "1" ]] || die "Automatic expansion requires single-device btrfs."
        ;;
    *)
        die "Unsupported root filesystem: $ROOT_FS"
        ;;
esac

# ------------------------------------------------------------
# Confirmation
# ------------------------------------------------------------

if [[ "$DRY_RUN" == true ]]; then
    echo
    echo "DRY-RUN mode enabled. No changes will be made."
elif [[ "$AUTO_YES" != true ]]; then
    echo
    echo "This script will attempt to expand / to use all available"
    echo "space on its underlying physical disk."
    echo "For LVM, ALL free space in the volume group will be allocated to root."
    echo
    read -r -p "Continue? [y/N] " answer

    case "$answer" in
        y|Y|yes|YES)
            ;;
        *)
            echo "Cancelled."
            exit 0
            ;;
    esac
fi

# ------------------------------------------------------------
# Grow a partition
# ------------------------------------------------------------

grow_partition() {
    local partition="$1"
    local part_type
    local parent
    local part_num
    local disk
    local output
    local rc

    part_type="$(trim "$(lsblk -dn -o TYPE "$partition")")"

    [[ "$part_type" == "part" ]] || return 0

    parent="$(trim "$(lsblk -dn -o PKNAME "$partition")")"
    part_num="$(trim "$(lsblk -dn -o PARTN "$partition")")"

    [[ -n "$parent" ]] ||
        die "Unable to determine parent disk for $partition"

    [[ -n "$part_num" ]] ||
        die "Unable to determine partition number for $partition"

    disk="/dev/$parent"

    [[ "$(trim "$(lsblk -dn -o TYPE "$disk")")" == "disk" ]] ||
        die "Partition parent is not a plain disk: $disk"

    require_command growpart

    log "Expanding partition $partition on $disk"

    echo "+ growpart $disk $part_num"

    if [[ "$DRY_RUN" == true ]]; then
        return 0
    fi

    set +e
    output="$(growpart "$disk" "$part_num" 2>&1)"
    rc=$?
    set -e

    echo "$output"

    if [[ $rc -ne 0 ]]; then
        # growpart may report NOCHANGE if the partition already
        # occupies all available disk space.
        if grep -qi "NOCHANGE" <<<"$output"; then
            echo "Partition already uses all available disk space."
        else
            die "growpart failed for $partition"
        fi
    fi

    if command -v udevadm >/dev/null 2>&1; then
        run udevadm settle
    fi

    if command -v partprobe >/dev/null 2>&1; then
        run partprobe "$disk" || true
    fi
}

# ------------------------------------------------------------
# Resize filesystem
# ------------------------------------------------------------

resize_filesystem() {
    local device="$1"
    local fs="$2"

    log "Expanding $fs filesystem"

    case "$fs" in
        ext4)
            require_command resize2fs
            run resize2fs "$device"
            ;;

        xfs)
            require_command xfs_growfs
            run xfs_growfs /
            ;;

        btrfs)
            require_command btrfs
            run btrfs filesystem resize max /
            ;;

        *)
            die "Unsupported filesystem: $fs"
            ;;
    esac
}

# ------------------------------------------------------------
# Determine whether root is LVM
# ------------------------------------------------------------

ROOT_TYPE="$(trim "$(lsblk -dn -o TYPE "$ROOT_SRC" 2>/dev/null || true)")"

if [[ "$ROOT_TYPE" == "lvm" ]] || { command -v lvs >/dev/null 2>&1 && lvs "$ROOT_SRC" >/dev/null 2>&1; }; then

    # ========================================================
    # LVM
    # ========================================================

    require_command lvs
    require_command pvs
    require_command vgs
    require_command pvresize
    require_command lvextend

    # LVM accepts mapper paths, while readlink may have resolved root to /dev/dm-N.
    ROOT_SRC="$(lsblk -dnpo NAME "$ROOT_SRC")"

    log "LVM root filesystem detected"

    VG="$(trim "$(lvs --noheadings -o vg_name "$ROOT_SRC")")"
    LV="$(trim "$(lvs --noheadings -o lv_name "$ROOT_SRC")")"
    LV_PATH="$(trim "$(lvs --noheadings -o lv_path "$ROOT_SRC")")"

    [[ -n "$VG" ]] || die "Unable to determine LVM volume group."
    [[ -n "$LV" ]] || die "Unable to determine LVM logical volume."
    [[ -n "$LV_PATH" ]] || die "Unable to determine logical volume path."

    echo "Volume Group    : $VG"
    echo "Logical Volume  : $LV"
    echo "LV Path         : $LV_PATH"

    mapfile -t PVS < <(
        pvs --noheadings -o pv_name,vg_name |
        awk -v vg="$VG" '$2 == vg {print $1}'
    )

    if [[ ${#PVS[@]} -ne 1 ]]; then
        die "Volume group '$VG' contains ${#PVS[@]} physical volumes.
Automatic expansion is intentionally disabled for multi-PV LVM."
    fi

    PV="$(trim "${PVS[0]}")"

    [[ -b "$PV" ]] || die "LVM PV is not a block device: $PV"

    PV_TYPE="$(trim "$(lsblk -dn -o TYPE "$PV" 2>/dev/null || true)")"

    echo "Physical Volume : $PV"
    echo "PV Type         : $PV_TYPE"

    case "$PV_TYPE" in
        part)
            # Grow the disk partition first.
            grow_partition "$PV"
            ;;

        disk)
            # LVM directly on an entire disk.
            echo "PV uses the whole disk; partition expansion is unnecessary."
            ;;

        crypt)
            die "LUKS/dm-crypt detected. Automatic expansion is disabled."
            ;;

        raid*|md)
            die "RAID detected. Automatic expansion is disabled."
            ;;

        *)
            die "Unsupported LVM PV type: $PV_TYPE"
            ;;
    esac

    # Let LVM see the newly available physical space.
    log "Expanding LVM physical volume"

    run pvresize "$PV"

    log "LVM status before logical volume expansion"

    if [[ "$DRY_RUN" != true ]]; then
        pvs
        vgs
        lvs
    fi

    # Allocate ALL free extents in the VG to root LV.
    log "Expanding root logical volume to use all free space"

    if [[ "$DRY_RUN" == true ]]; then
        echo "+ lvextend -l +100%FREE $LV_PATH"
        resize_filesystem "$LV_PATH" "$ROOT_FS"
    else
        # We deliberately resize the LV and filesystem separately
        # so filesystem handling is explicit and predictable.
        FREE_EXTENTS="$(trim "$(vgs --noheadings -o vg_free_count "$VG")")"

        [[ "$FREE_EXTENTS" =~ ^[0-9]+$ ]] || die "Unable to determine free LVM extents."

        if (( FREE_EXTENTS > 0 )); then
            lvextend -l +100%FREE "$LV_PATH"
        else
            echo "LVM volume group has no unallocated extents."
        fi

        resize_filesystem "$LV_PATH" "$ROOT_FS"
    fi

else

    # ========================================================
    # Normal non-LVM root partition
    # ========================================================

    log "Normal partition root filesystem detected"

    ROOT_TYPE="$(trim "$(lsblk -dn -o TYPE "$ROOT_SRC")")"

    case "$ROOT_TYPE" in
        part)
            grow_partition "$ROOT_SRC"
            resize_filesystem "$ROOT_SRC" "$ROOT_FS"
            ;;

        disk)
            echo "Root filesystem already resides directly on the whole disk."
            resize_filesystem "$ROOT_SRC" "$ROOT_FS"
            ;;

        crypt)
            die "LUKS/dm-crypt detected. Automatic expansion is disabled."
            ;;

        raid*|md)
            die "RAID detected. Automatic expansion is disabled."
            ;;

        *)
            die "Unsupported root block device type: $ROOT_TYPE"
            ;;
    esac
fi

# ------------------------------------------------------------
# Result
# ------------------------------------------------------------

if [[ "$DRY_RUN" == true ]]; then
    log "Dry run completed; no changes were made"
else
    log "Expansion completed"
fi

echo
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS

echo
df -hT /

if command -v pvs >/dev/null 2>&1; then
    echo
    pvs 2>/dev/null || true
fi

if command -v vgs >/dev/null 2>&1; then
    vgs 2>/dev/null || true
fi

if command -v lvs >/dev/null 2>&1; then
    lvs 2>/dev/null || true
fi

echo
echo "Done."
