#!/usr/bin/env bash
# Run as root in a disposable container:
# docker run --rm -v "$PWD:/repo:ro" ubuntu:24.04 bash /repo/tests/expand-root-dry-run.sh
set -euo pipefail

script="$(cd "$(dirname "$0")/../src" && pwd)/expand-root.sh"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
export ROOT_FIXTURE="$fixture"
mkdir "$fixture/bin"
mknod "$fixture/root-lv" b 240 1
mknod "$fixture/pv" b 240 2

cat > "$fixture/bin/mock" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
case "${0##*/}" in
    findmnt)
        case "$*" in
            *SOURCE*) echo "$ROOT_FIXTURE/root-lv" ;;
            *FSTYPE*) echo ext4 ;;
        esac
        ;;
    lsblk)
        case "$*" in
            '-sn -o TYPE '*) printf 'lvm\npart\n%s\n' "${TEST_BOTTOM_LAYER:-disk}" ;;
            '-dn -o TYPE '*root-lv) echo lvm ;;
            '-dn -o TYPE '*pv) echo part ;;
            '-dn -o TYPE /dev/mock-disk') echo disk ;;
            '-dnpo NAME '*) echo "$ROOT_FIXTURE/root-lv" ;;
            '-dn -o PKNAME '*) echo mock-disk ;;
            '-dn -o PARTN '*) echo 1 ;;
            '-o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS') : ;;
            *) echo "Unexpected lsblk query: $*" >&2; exit 1 ;;
        esac
        ;;
    lvs)
        case "$*" in
            *vg_name*) echo test-vg ;;
            *lv_name*) echo root ;;
            *lv_path*) echo "$ROOT_FIXTURE/root-lv" ;;
        esac
        ;;
    pvs)
        echo "$ROOT_FIXTURE/pv test-vg"
        if [[ ${TEST_MULTI_PV:-false} == true ]]; then
            echo "$ROOT_FIXTURE/another-pv test-vg"
        fi
        ;;
    vgs|df) : ;;
    *) echo "Dry-run attempted a mutation: ${0##*/} $*" >&2; exit 99 ;;
esac
MOCK
chmod +x "$fixture/bin/mock"
for command in findmnt lsblk lvs pvs vgs df growpart pvresize lvextend resize2fs; do
    ln -s mock "$fixture/bin/$command"
done
export PATH="$fixture/bin:$PATH"

for arguments in '--dry-run' '--yes --dry-run'; do
    read -r -a flags <<<"$arguments"
    output="$(bash "$script" "${flags[@]}")"
    grep -Fq '+ growpart /dev/mock-disk 1' <<<"$output"
    grep -Fq "+ pvresize $fixture/pv" <<<"$output"
    grep -Fq "+ lvextend -l +100%FREE $fixture/root-lv" <<<"$output"
    grep -Fq "+ resize2fs $fixture/root-lv" <<<"$output"
    grep -Fq 'Dry run completed; no changes were made' <<<"$output"
done

for layer in crypt raid1; do
    if output="$(TEST_BOTTOM_LAYER="$layer" bash "$script" --yes 2>&1)"; then
        echo "Unsupported layer accepted: $layer" >&2
        exit 1
    fi
    grep -Fq "Unsupported storage layer below root: $layer" <<<"$output"
done
if output="$(TEST_MULTI_PV=true bash "$script" --yes 2>&1)"; then
    echo 'Multi-PV LVM accepted' >&2
    exit 1
fi
grep -Fq 'Automatic expansion is intentionally disabled for multi-PV LVM.' <<<"$output"
echo 'PASS: LVM dry-runs plan all growth without mutations; encrypted, RAID, and multi-PV layouts are rejected.'
