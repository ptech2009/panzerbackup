#!/usr/bin/env bash
# Sign locally before tagging. CI only verifies the committed signature.
set -euo pipefail
cd "$(dirname -- "$0")/.."
project="panzerbackup"
script="panzerbackup.sh"
version="$(sed -n 's/^VERSION="\([^"]*\)"$/\1/p' "$script" | head -n 1)"
tag="v${version#v}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
namespace="https://github.com/ptech2009/$project/releases/tag/$tag"
key="$(sed -n 's/^RELEASE_KEY="\(ssh-ed25519 [A-Za-z0-9+/=]*\)"$/\1/p' "$script")"
[[ -n "$key" ]] || exit 1
verify() {
    ssh-keygen -Y verify -f <(printf 'release %s\n' "$key") -I release \
        -n "$namespace" -s "$1" < "$script"
}
case "${1:-}" in
    --sign)
        signing_key="${RELEASE_SIGNING_KEY:-$HOME/.config/ptech-release-signing/$project}"
        tmp="$(mktemp "./$script.sig.XXXXXXXX")"
        trap 'rm -f -- "$tmp"' EXIT
        ssh-keygen -Y sign -f "$signing_key" -n "$namespace" < "$script" > "$tmp"
        verify "$tmp"
        chmod 644 "$tmp"
        mv -T -- "$tmp" "$script.sig"
        ;;
    --verify)
        [[ "${2:-$tag}" == "$tag" ]] || { echo "Expected release tag $tag" >&2; exit 1; }
        verify "$script.sig"
        ;;
    *) echo "Usage: $0 --sign | --verify [tag]" >&2; exit 2 ;;
esac
