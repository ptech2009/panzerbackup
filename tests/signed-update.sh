#!/usr/bin/env bash
# Test only the update functions, with a temporary key, a local curl stub and
# a disposable installation. No network, repository, disks or root required.
# shellcheck disable=SC2034,SC2317,SC2329
set -euo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/panzerbackup.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
export HOME="$work" RUN_DIR="$work/run" START_LOCK_DIR="$work/run/start.lock"
mkdir -p "$RUN_DIR"
# shellcheck disable=SC1090
source <(sed -n '/^# GitHub release notice/,/^# End of signed updates/p' "$script")
VERSION="9.9.9"
M() { printf '%s\n' "$2"; }
busy=no
is_running() { [[ "$busy" == yes ]]; }
fail() { echo "FAIL $*" >&2; exit 1; }
tag=v9.10.0
asset_url="$RELEASES_URL/download/$tag/$RELEASE_ASSET"
mock_redirect="$RELEASES_URL/tag/$tag"
curl() {
    local output=
    while (( $# )); do
        case "$1" in
            --head) printf '%s' "$mock_redirect"; return 0 ;;
            --output) output="$2"; shift ;;
            "$asset_url") cp "$work/new" "$output"; return ;;
            "$asset_url.sig") cp "$work/new.sig" "$output"; return ;;
        esac
        shift
    done
    return 1
}
[[ "$(github_latest_tag)" == "$tag" ]] || fail 'valid redirect'
for mock_redirect in "https://example.org/tag/$tag" "$RELEASES_URL/tag/v1.0.0-rc1" "$RELEASES_URL/tag/v1.2.3/extra" ""; do
    if github_latest_tag >/dev/null; then fail 'invalid redirect'; fi
done
newer_release "$tag" v9.9.9 || fail 'numeric version ordering'
if newer_release "$tag" "$tag" || newer_release v9.9.9 "$tag"; then fail 'same or older'; fi

ssh-keygen -q -t ed25519 -N '' -f "$work/key"
RELEASE_KEY="$(cut -d' ' -f1-2 "$work/key.pub")"
UPDATE_PATH="$work/installed copy.sh"
printf '#!/bin/bash\n# original\n' > "$UPDATE_PATH"
chmod 750 "$UPDATE_PATH"
cp "$UPDATE_PATH" "$work/original"
UPDATE_FILE_ID="$(update_file_id)"
candidate() { printf '#!/bin/bash\nVERSION="%s"\n' "${tag#v}" > "$work/new"; }
sign() { ssh-keygen -Y sign -q -f "$work/key" -n "${1:-$RELEASES_URL/tag/$tag}" < "$work/new" > "$work/new.sig"; }
reject() {
    if install_signed_update "$tag" >/dev/null 2>&1; then fail "$1"; fi
    cmp -s "$work/original" "$UPDATE_PATH" || fail "changed original after $1"
    if compgen -G "$UPDATE_PATH.bak-*" >/dev/null; then fail "unexpected backup after $1"; fi
}
candidate; sign
printf '\ntouch "%s"\n' "$work/executed" >> "$work/new"
reject tampered
candidate; sign "$RELEASES_URL/tag/v9.9.9"; reject replay
sign "https://github.com/example/other/releases/tag/$tag"; reject other-project
echo 'VERSION="0.0.1"' > "$work/new"; sign; reject wrong-version
candidate; echo 'if' >> "$work/new"; sign; reject invalid-syntax
candidate; sign
busy=yes; reject active-job; busy=no
touch -d yesterday "$UPDATE_PATH"; reject changed-target
UPDATE_FILE_ID="$(update_file_id)"
install_signed_update "$tag"
cmp -s "$work/new" "$UPDATE_PATH" || fail 'new script'
cmp -s "$work/original" "$UPDATE_PATH".bak-* || fail 'backup copy'
[[ "$(stat -c %a "$UPDATE_PATH")" == 750 ]] || fail 'permissions'
[[ ! -e "$work/executed" ]] || fail 'executed downloaded code'
if compgen -G "$work/.script-update.*" >/dev/null; then fail 'leftover staging directory'; fi
echo 'PASS version comparisons, update verification, job guard, installation and backup'
