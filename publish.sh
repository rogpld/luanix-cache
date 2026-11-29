#!/usr/bin/env bash
set -euo pipefail

system=$1
tag=${TAG:-cache}
flake=${FLAKE:-github:nix-community/emacs-overlay}
upstream=${UPSTREAM:-https://cache.nixos.org}

work=$(mktemp -d)
store="$work/store"
key="$work/key.sec"
index="$work/$system.json"
trap 'rm -rf "$work"' EXIT

umask 077
printf '%s' "$NIX_SECRET_KEY" > "$key"
umask 022

echo '{}' > "$index"
: > "$work/closure"
for attr in $(jq -r --arg s "$system" '.[$s][]' packages.json); do
    echo "building $attr for $system"
    out=$(nix build --no-link --print-out-paths --accept-flake-config "$flake#packages.$system.$attr")
    jq --arg a "$attr" --arg p "$out" '.[$a] = $p' "$index" > "$index.tmp"
    mv "$index.tmp" "$index"
    nix path-info --recursive "$out" >> "$work/closure"
done

sort -u "$work/closure" | while read -r path; do
    if ! nix path-info --store "$upstream" "$path" > /dev/null 2>&1; then
        echo "$path"
    fi
done > "$work/missing"
echo "$(wc -l < "$work/missing") store paths are not on $upstream"

if [ -s "$work/missing" ]; then
    xargs nix copy --to "file://$store?compression=zstd&secret-key=$key" < "$work/missing"
fi
mkdir -p "$store/nar"

for narinfo in "$store"/*.narinfo; do
    [ -e "$narinfo" ] || continue
    sed -i.orig 's|^URL: nar/|URL: |' "$narinfo"
    rm -f "$narinfo.orig"
done

existing=$(gh release view "$tag" --json assets --jq '.assets[].name')
nars=()
for nar in "$store"/nar/*; do
    [ -e "$nar" ] || continue
    if ! grep -qxF "$(basename "$nar")" <<< "$existing"; then
        nars+=("$nar")
    fi
done
if [ "${#nars[@]}" -gt 0 ]; then
    gh release upload "$tag" "${nars[@]}"
fi

narinfos=()
for narinfo in "$store"/*.narinfo; do
    [ -e "$narinfo" ] && narinfos+=("$narinfo")
done
gh release upload "$tag" "${narinfos[@]}" "$index" --clobber
echo "published $(jq -c . "$index")"
