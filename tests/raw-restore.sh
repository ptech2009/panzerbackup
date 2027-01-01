#!/usr/bin/env bash
# File-only tests. A target marker makes any premature write visible.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
script="$(cd "$(dirname "$0")"/.. && pwd)/panzerbackup.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export HOME="$work" GNUPGHOME="$work/gnupg" LANG_CHOICE=de
export RUN_DIR="$work/run" BACKUP_DIR_OVERRIDE="$work/backup" DISK_OVERRIDE="$work/unused"
mkdir -m 700 "$GNUPGHOME" "$RUN_DIR" "$BACKUP_DIR_OVERRIDE"
# shellcheck disable=SC1090
source <(sed '/^# ===.*Entry \/ CLI/,$d' "$script")
have_tty(){ return 1; }
validate_restore_target(){ [[ "$1" == "$work/disk" ]] && echo "$1"; }
capacity=8192
raw_target_info(){ echo "$capacity 512 5"; }
ASK(){ touch "$work/asked"; return 0; }
post_action_maybe(){ touch "$work/post"; }
run_inhibited(){ shift; "$@"; }
TARGET_DISK="$work/disk"
echo untouched > "$TARGET_DISK"
head -c 8192 /dev/zero > "$work/data"
printf 'sample' | dd of="$work/data" conv=notrunc status=none
echo 'test passphrase' > "$work/secret"
prefix="$BACKUP_DIR/panzer_fixture"
seal(){ sha256sum "$RESTORE_CANDIDATE_OVERRIDE" > "$RESTORE_CANDIDATE_OVERRIDE.sha256"; }
refuse(){
  if do_restore > "$work/out" 2>&1; then cat "$work/out"; exit 1; fi
  [[ "$(<"$TARGET_DISK")" == untouched && ! -e "$work/post" ]]
  if compgen -G "$RUN_DIR/raw.*" >/dev/null; then exit 1; fi
}
for opt in '--target-bytes 123' '--dry-run --target-bytes 0' '--dry-run --target-bytes 1 --target /dev/never' \
           '--dry-run --target-bytes 1e5' '--fit' '--luks-passfile /nonexistent'; do
  # shellcheck disable=SC2086
  if (parse_restore_flags $opt) >/dev/null 2>&1; then exit 1; fi
done
RESTORE_CANDIDATE_OVERRIDE="$prefix.img.zst.gpg"
printf 'unit: sectors\nsector-size: 4096\n/dev/sda1 : start=  3, size= 5, type=83\n' > "$prefix.sfdisk"
touch "$RESTORE_CANDIDATE_OVERRIDE"
refuse
grep -q '32768 B' "$work/out"
printf 'unit: sectors\nsector-size: 512\nlast-lba: 4000797326\n' > "$prefix.sfdisk"
out="$(bash "$script" restore --dry-run --target-bytes 1000000000000 2>&1 && echo unexpected || true)"
[[ "$out" == *'2048408231424 B'* && "$out" == *'1000000000000 B'* && "$out" != *unexpected* ]]
[[ ! -e "$work/asked" ]]
echo 'PASS legacy bounds, simulated 1 TB, option validation, no GPG prompt'
printf 'unit: sectors\nsector-size: 512\nlast-lba: 4\n' > "$prefix.sfdisk"
cp "$work/data" "$prefix.img"
zstd -q "$prefix.img" -o "$prefix.img.zst"
for ext in img img.zst; do
  gpg --quiet --batch --yes --pinentry-mode loopback --passphrase-file "$work/secret" \
      --symmetric --output "$prefix.$ext.gpg" "$prefix.$ext"
done
for ext in img img.zst img.gpg img.zst.gpg; do
  RESTORE_CANDIDATE_OVERRIDE="$prefix.$ext"
  ENCRYPT_PASSPHRASE="$(<"$work/secret")"
  seal
  capacity=8191
  RESTORE_DRY_RUN=--dry-run; refuse
  grep -q '8192 B' "$work/out" && grep -q '8191 B' "$work/out" || exit 1
  RESTORE_DRY_RUN=""; refuse
  [[ ! -e "$work/asked" ]]
  capacity=8192
  RESTORE_DRY_RUN=--dry-run
  do_restore > "$work/out"
  [[ ! -e "$work/post" && ! -e "$work/asked" && "$(<"$TARGET_DISK")" == untouched ]]
  RESTORE_DRY_RUN=""
  do_restore > "$work/out"
  cmp "$work/data" "$TARGET_DISK"
  [[ -f "$work/asked" && -f "$work/post" ]]
  if compgen -G "$RUN_DIR/raw.*" >/dev/null; then exit 1; fi
  rm -- "$work/asked" "$work/post"
  echo untouched > "$TARGET_DISK"
  echo "PASS $ext dry run, 1 byte short, exact fit, write and cleanup"
done
RESTORE_CANDIDATE_OVERRIDE="$prefix.img.zst"
sha256sum "$work/data" > "$RESTORE_CANDIDATE_OVERRIDE.sha256"
refuse
truncate -s -1 "$RESTORE_CANDIDATE_OVERRIDE"
seal
refuse
[[ ! -e "$work/asked" ]]
RESTORE_CANDIDATE_OVERRIDE="$prefix.img"
seal
( raw_target_info(){ return 1; }; refuse )
( ASK(){ capacity=4096; }; refuse )
( ASK(){ echo changed >> "$RESTORE_CANDIDATE_OVERRIDE"; }; refuse )
echo 'PASS checksum mismatch, truncated stream, missing/changed capacity and changed source'
