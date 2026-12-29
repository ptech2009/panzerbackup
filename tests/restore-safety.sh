#!/usr/bin/env bash
# shellcheck disable=SC2034  # Used by functions loaded from the script.
# No root, block devices, real snapshots or existing backups.
set -euo pipefail
script="$(cd "$(dirname "$0")"/.. && pwd)/panzerbackup.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export HOME="$work" GNUPGHOME="$work/gnupg" LANG_CHOICE=de
export RUN_DIR="$work/run" BACKUP_DIR_OVERRIDE="$work/backup" DISK_OVERRIDE="$work/unused"
mkdir -m 700 "$GNUPGHOME" "$RUN_DIR" "$BACKUP_DIR_OVERRIDE" "$work/dev"
printf 'demo-only\n' > "$RUN_DIR/passphrase"
sed '/^# ===.*Entry \/ CLI/,$d' "$script" > "$work/defs"
export ENCRYPT_MODE=gpg POST_ACTION=reboot PB_INTERNAL=1
# shellcheck disable=SC1090
source "$work/defs" __pve-dr-worker
[[ $ENCRYPT_MODE == gpg && $POST_ACTION == reboot ]]
POST_ACTION=none
declare -A PB_R_VOLUMES=()
PB_R_VG=pve
PB_MF="$work/manifest"
printf 'VOL\thost-root\tpve\troot\tclassic\t4\t4\tdata\t\t\tvolumes/vol_pve__root.img\ts1\nVOL\tguest\tpve\tvm-100\tthin\t5\t5\tdata\tqemu/100\tscsi0\tvolumes/vol_pve__vm-100.img\ts2\n' > "$PB_MF"
pbdr_index_volumes "$PB_MF"
pbdr_stream_body() {
  pzb_w_header
  pzb_w_member_text volumes/vol_pve__root.img root
  pzb_w_member_text volumes/vol_pve__vm-100.img guest
  pzb_w_member_text SHA256SUMS "$PZB_SUMS"
  pzb_w_end
}
PB_PART="$work/encrypted.pzb.part"
pve_dr_write_bundle
pzb_file_is_encrypted "$PB_PART"
pzb_prepare_read "$PB_PART"
pzb_verify_file "$PB_PART" restore
(
  PB_R_VOLUMES[volumes/vol_pve__missing.img]='pve|missing|classic|42'
  if pzb_verify_file "$PB_PART" restore; then exit 1; fi
)
echo 'PASS encrypted worker and verification'
# Substitute only the device checks and destination directory for the restore.
sed -n '/^pbdr_restore_apply_member()/,/^}/p' "$script" |
  sed 's@dev="/dev/$vg/$lv"@dev="$work/dev/$lv"@;s/-b "$dev"/-f "$dev"/' > "$work/apply"
grep -qF 'dev="$work/dev/$lv"' "$work/apply"
# shellcheck disable=SC1090
source "$work/apply"
pbdr_restore_prepare_disk() { :; }
PB_R_TARGET="$work/unused"
touch "$work/dev/root" "$work/dev/vm-100"
pzb_decode "$PB_PART" | (
  pzb_r_open
  pzb_r_next
  pbdr_restore_apply_member
  pzb_r_next
  pbdr_restore_apply_member
  [[ ${#PB_R_VOLUMES[@]} == 0 ]]
  cat >/dev/null
)
[[ $(<"$work/dev/root") == root && $(<"$work/dev/vm-100") == guest ]]
echo 'PASS host and guest restored from the same stream'
(
  pzb_r_member(){ printf ok; }
  broken_writer(){ cat >/dev/null; return 17; }
  if pbdr_write_member broken_writer ignored; then exit 1; fi
)
(
  validate_restore_target(){ printf '%s\n' "$1"; }
  ensure_tools(){ :; }
  ASK(){ return 0; }
  run_inhibited(){ return 23; }
  post_action_maybe(){ touch "$work/unexpected"; }
  sed -n '/^do_restore()/,/^}/p' "$script" | sed 's/-b "$restore_disk"/-f "$restore_disk"/g' > "$work/raw"
  # shellcheck disable=SC1090
  source "$work/raw"
  TARGET_DISK="$work/target"
  touch "$TARGET_DISK"
  RESTORE_CANDIDATE_OVERRIDE="$BACKUP_DIR/demo.img.zst"
  (cd "$BACKUP_DIR" && echo data > demo.img.zst && sha256sum demo.img.zst > demo.img.zst.sha256)
  rc=0
  do_restore >/dev/null || rc=$?
  [[ $rc == 23 && ! -e "$work/unexpected" ]]
)
echo 'PASS failed writes propagate and suppress post actions'
DATE=2026-01-03_00-00-00
IMG_PREFIX="panzer_demo_$DATE"
old="$BACKUP_DIR/panzer_demo_2026-01-01_00-00-00.img.zst"
latest="$BACKUP_DIR/panzer_demo_2026-01-02_00-00-00.img.zst"
other="$BACKUP_DIR/panzer_demo_other_2026-01-01_00-00-00.img.zst"
touch -d yesterday "$old" "$other"
touch "$latest" "$BACKUP_DIR/foreign.part" "$latest.part"
touch -d '2 days ago' "$old.part" "$other.part"
ln -s "$latest" "$BACKUP_DIR/LATEST_OK"
cleanup_stale_partial_files >/dev/null
[[ -e "$BACKUP_DIR/foreign.part" && ! -e "$old.part" && -e "$other.part" && -e "$latest.part" ]]
get_free_bytes(){ echo 1; }
compute_space_requirements(){ SPACE_REQUIRED_BYTES=100000; }
low_space_hints(){ :; }
if (cleanup_oldest_backups_until_enough_space) </dev/null >/dev/null 2>&1; then exit 1; fi
[[ -e "$latest" && -e "$other" && ! -e "$old" ]]
if (parse_restore_flags --bad --dry-run) >/dev/null 2>&1; then exit 1; fi
echo 'PASS foreign partials, last backup, shared disk and invalid flags'

# Nur die Signalbehandlung der Worker mit einem echten Kindprozess ausführen.
# Keine Gäste, Snapshots, Blockgeräte oder Aktionen nach der Sicherung.
sed -n "/<< 'EOFWORKER'$/,/^EOFWORKER$/p" "$script" |
  sed '1d;$d' | sed '/^{$/,$d' > "$work/raw-worker"
cat >> "$work/raw-worker" <<'EOF'
touch "$TEMP_FILE" "$TEMP_SHA" "$BACKUP_DIR/$IMG_PREFIX.sfdisk"
run_active sleep 20
EOF
cat > "$work/pve-worker" <<'EOF'
source "$RUN_DIR/../defs"
pve_run_id_new(){ :; }
pve_snap_cleanup_orphans(){ :; }
pbdr_stage_init(){ :; }
pve_dr_prepare_target(){ PB_FINAL="$TEST_TARGET"; }
pbdr_collect_hardware(){ :; }
pbdr_collect_config(){ :; }
pbdr_collect_disk(){ :; }
pve_dr_make_snapshots(){ :; }
pbdr_write_manifest(){ :; }
pve_monitor_stop(){ :; }
pve_release_all_guests(){ :; }
pve_watchdog_disarm(){ :; }
pve_snap_cleanup_run(){ sleep 1.5; touch "$RUN_DIR/finished"; }
pve_dr_write_bundle(){
  touch "$PB_PART"
  if [[ "${TEST_MONITOR:-}" == yes ]]; then
    PB_ABORT_FILE="$RUN_DIR/mock.abort"
    status_msg 'Speicherpool zu voll (92 %)' 'Storage pool too full (92 %)' > "$PB_ABORT_FILE"
    kill -TERM "$$"
  fi
  sleep 20
}
pve_dr_backup_run || exit 1
EOF
ASK(){ return 0; }
resume_orphans(){ :; }
export BACKUP_DIR STATUS_FILE PASSPHRASE_FILE PID_FILE IMG_PREFIX
for mode in raw pve; do
  if [[ "$mode" == raw ]]; then ext=img.zst; else ext=pzb; fi
  export FINAL_FILE="$BACKUP_DIR/$IMG_PREFIX.$ext"
  export TEMP_FILE="$FINAL_FILE.part" TEMP_SHA="$FINAL_FILE.sha256.part"
  TEST_TARGET="$FINAL_FILE" setsid bash "$work/$mode-worker" > "$work/$mode.log" 2>&1 &
  pid=$!
  echo "$pid" > "$PID_FILE"
  for ((i=0; i<100; i++)); do
    [[ -f "$TEMP_FILE" ]] && break
    sleep 0.05
  done
  [[ -f "$TEMP_FILE" ]] || { cat "$work/$mode.log"; exit 1; }
  do_stop
  rc=0; wait "$pid" || rc=$?
  [[ "$rc" == 143 && ! -e "$TEMP_FILE" && ! -e "$TEMP_SHA" && ! -e "$BACKUP_DIR/$IMG_PREFIX.sfdisk" ]]
  [[ ! -e "$PID_FILE" && -e "$latest" && -e "$BACKUP_DIR/foreign.part" ]]
  if [[ "$mode" == pve ]]; then [[ -e "$RUN_DIR/finished" ]]; fi
  echo "PASS $mode stop removes partial files and waits for cleanup"
done

# Der Speicherwächter beendet den Worker per TERM. Beide Übersetzungen müssen
# erhalten bleiben und die Teildatei muss auch in diesem Fall verschwinden.
mv "$RUN_DIR/finished" "$RUN_DIR/finished-stop"
rc=0
TEST_TARGET="$FINAL_FILE" TEST_MONITOR=yes bash "$work/pve-worker" > "$work/monitor.log" 2>&1 || rc=$?
[[ "$rc" == 143 && -e "$RUN_DIR/finished" && ! -e "$TEMP_FILE" ]]
[[ "$(LANG_CHOICE=de get_status)" == 'FEHLER: Sicherung abgebrochen: Speicherpool zu voll (92 %)' ]]
[[ "$(LANG_CHOICE=en get_status)" == 'ERROR: Backup aborted: Storage pool too full (92 %)' ]]
echo "PASS PVE monitor abort and cleanup in both languages"
