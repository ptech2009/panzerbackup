#!/usr/bin/env bash
# Optional end-to-end test. Uses libguestfs and regular files only.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
script="$(cd "$(dirname "$0")"/.. && pwd)/panzerbackup.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export LANG_CHOICE=en RUN_DIR="$work/run" BACKUP_DIR_OVERRIDE="$work/backup" DISK_OVERRIDE="$work/none"
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME" "$RUN_DIR" "$BACKUP_DIR_OVERRIDE" "$work/staging area"
# shellcheck disable=SC1090
source <(sed '/^# ===.*Entry \/ CLI/,$d' "$script")
validate_restore_target(){ [[ "$1" == "$work/output" ]] && echo "$1"; }
raw_target_info(){ echo "536870912 512 1"; }
run_inhibited(){ shift; "$@"; }
post_action_maybe(){ touch "$work/post"; }
ASK(){ touch "$work/asked"; return 0; }
echo test-secret > "$work/luks"
cat > "$work/fixture.py" <<'PY'
import os
import sys
import guestfs

mode, path, layout = sys.argv[1:]
create = mode == "create"
if create:
    with open(path, "xb") as f:
        f.truncate(768 * 1024**2)
else:
    assert os.path.getsize(path) == 512 * 1024**2
g = guestfs.GuestFS(python_return_dict=True)
g.set_backend("direct")
g.add_drive_opts(path, format="raw", readonly=not create)
g.launch()
disk, = g.list_devices()
if create:
    g.part_init(disk, "gpt")
    g.part_add(disk, "p", 2048, 133119)
    g.part_set_gpt_type(disk, 1, "c12a7328-f81f-11d2-ba4b-00a0c93ec93b")
    g.part_add(disk, "p", 133120, 264191)
    g.part_add(disk, "p", 264192, -2049)
    g.mkfs("vfat", disk + "1")
    g.mount(disk + "1", "/")
    g.mkdir_p("/EFI/ubuntu")
    g.write("/EFI/ubuntu/grubx64.efi", b"fixture loader")
    g.umount_all()
    g.mkfs("ext4", disk + "2")
else:
    g.mount_ro(disk + "1", "/")
    assert g.read_file("/EFI/BOOT/BOOTX64.EFI") == b"fixture loader"
    g.umount_all()
dev = disk + "3"
if layout == "lukslvm":
    if create:
        g.luks_format(dev, "test-secret", 0)
    g.cryptsetup_open(dev, "test-secret", "testvol", crypttype="luks")
    pv = "/dev/mapper/testvol"
    if create:
        g.pvcreate(pv)
        g.vgcreate("testvg", [pv])
        g.lvcreate("root", "testvg", 96)
        g.mkfs("ext4", "/dev/testvg/root")
        g.lvcreate_free("home", "testvg", 100)
    else:
        g.lvm_scan(True)
        assert g.vfs_type("/dev/testvg/root") == "ext4"
    dev = "/dev/testvg/home"
if create:
    g.mkfs("ext4", dev)
    g.mount(dev, "/")
    g.write("/sample", b"preserve me")
    g.chown(123, 456, "/sample")
    g.chmod(0o640, "/sample")
    g.setxattr("user.test", "abc", 3, "/sample")
    g.ln("/sample", "/hardlink")
else:
    g.mount_ro(dev, "/")
    assert g.read_file("/sample") == b"preserve me"
    st = g.statns("/sample")
    assert (st["st_uid"], st["st_gid"], st["st_mode"] & 0o777) == (123, 456, 0o640)
    assert g.getxattr("/sample", "user.test") == b"abc"
    assert st["st_ino"] == g.statns("/hardlink")["st_ino"]
g.umount_all()
g.shutdown()
g.close()
PY

RESTORE_CANDIDATE_OVERRIDE="$BACKUP_DIR/panzer_fixture.img.zst"
parse_restore_flags --fit "$work/staging area" --luks-passfile "$work/luks" --target "$work/output" >/dev/null
for layout in plain lukslvm; do
  /usr/bin/python3 -I "$work/fixture.py" create "$work/$layout.img" "$layout"
  zstd -q -f "$work/$layout.img" -o "$RESTORE_CANDIDATE_OVERRIDE"
  if [[ "$layout" == lukslvm ]]; then
    echo test-gpg > "$work/gpg"
    gpg --batch --pinentry-mode loopback --passphrase-file "$work/gpg" --symmetric "$RESTORE_CANDIDATE_OVERRIDE"
    RESTORE_CANDIDATE_OVERRIDE+=".gpg"
    ENCRYPT_PASSPHRASE="$(<"$work/gpg")"
  fi
  sha256sum "$RESTORE_CANDIDATE_OVERRIDE" > "$RESTORE_CANDIDATE_OVERRIDE.sha256"
  echo untouched > "$TARGET_DISK"
  if [[ "$layout" == plain ]]; then
    ( RESTORE_DRY_RUN=--dry-run; do_restore )
    if ( raw_target_info(){ echo "145752064 512 1"; }; do_restore ); then exit 1; fi
  else
    echo wrong > "$work/wrong"
    if ( RESTORE_LUKS_FILE="$work/wrong"; do_restore ); then exit 1; fi
  fi
  [[ "$(<"$TARGET_DISK")" == untouched && ! -e "$work/asked" && ! -e "$work/post" ]]
  [[ -z "$(ls -A "$RESTORE_FIT_DIR")" ]]
  do_restore
  [[ -f "$work/asked" && -f "$work/post" && -z "$(ls -A "$RESTORE_FIT_DIR")" ]]
  sha256sum -c "$RESTORE_CANDIDATE_OVERRIDE.sha256"
  /usr/bin/python3 -I "$work/fixture.py" verify "$TARGET_DISK" "$layout"
  echo "PASS $layout smaller restore, EFI fallback, file content, uid/gid, mode, xattr, hardlink"
  rm -- "$work/asked" "$work/post" "$TARGET_DISK" "$work/$layout.img"
done
