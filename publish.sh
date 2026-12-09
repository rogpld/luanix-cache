#!/usr/bin/env bash
set -euo pipefail

system=$1
tag=${TAG:-cache}
flake=${FLAKE:-.}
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
    out=$(nix build --print-build-logs --no-link --print-out-paths --accept-flake-config "$flake#packages.$system.$attr")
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

release_id=$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq .id)

# Print the names of the release assets that finished their upload.
uploaded() {
    gh api --paginate "repos/{owner}/{repo}/releases/$release_id/assets?per_page=100" \
        --jq '.[] | select(.state == "uploaded") | .name'
}

# Upload the files that the release does not have yet. GitHub has a secondary
# rate limit for write requests, so upload in small batches, wait between them,
# and retry with the files that are still missing.
upload_missing() {
    local attempt file existing i
    local missing=()
    for attempt in 1 2 3 4 5 6; do
        existing=$(uploaded)
        missing=()
        for file in "$@"; do
            grep -qxF "$(basename "$file")" <<< "$existing" || missing+=("$file")
        done
        if [ "${#missing[@]}" -eq 0 ]; then
            return 0
        fi
        if [ "$attempt" -eq 6 ]; then
            break
        fi
        echo "uploading ${#missing[@]} assets (attempt $attempt)"
        for ((i = 0; i < ${#missing[@]}; i += 30)); do
            # --clobber only replaces an asset that an earlier upload left broken.
            if ! gh release upload "$tag" "${missing[@]:i:30}" --clobber; then
                sleep $((attempt * 60))
                break
            fi
            sleep 30
        done
    done
    echo "${#missing[@]} assets are not uploaded" >&2
    return 1
}

nars=()
for nar in "$store"/nar/*; do
    [ -e "$nar" ] && nars+=("$nar")
done
[ "${#nars[@]}" -eq 0 ] || upload_missing "${nars[@]}"

# A narinfo name is the hash of its store path, so an uploaded narinfo stays valid.
narinfos=()
for narinfo in "$store"/*.narinfo; do
    [ -e "$narinfo" ] && narinfos+=("$narinfo")
done
[ "${#narinfos[@]}" -eq 0 ] || upload_missing "${narinfos[@]}"

# Upload the index last and alone. --clobber deletes the old index first, so a
# failed upload removes it. Retry until the new index is in the release.
for attempt in 1 2 3 4 5; do
    if gh release upload "$tag" "$index" --clobber; then
        echo "published $(jq -c . "$index")"
        exit 0
    fi
    sleep $((attempt * 60))
done
echo "could not upload $(basename "$index")" >&2
exit 1
