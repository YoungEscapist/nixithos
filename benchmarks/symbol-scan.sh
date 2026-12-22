#!/usr/bin/env bash
# Compare the original set of readelf matches to the batched prefilter.
set -euo pipefail
export LC_ALL=C
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
nix-store -qR "${1:?pass a system store path}" > "$dir/paths"
while read -r path; do
  if [[ -d $path ]]; then
    find "$path" -type f \( -perm -u+x -o -name '*.so*' \) -print0
  fi
done < "$dir/paths" > "$dir/files"
cat > "$dir/scan" <<'SCRIPT'
for file; do
  if readelf -d "$file" 2>/dev/null | grep -E 'NEEDED.*lib(systemd|udev)\.so' >/dev/null; then
    printf '%s\0' "$file"
  fi
done
SCRIPT
scan() {
  xargs -0 -r -n 64 -P 8 sh "$dir/scan" | sort -z
}
filter() {
  xargs -0 -r -n 128 sh "$(dirname "$0")/../pkgs/filter-libraries.sh"
}
time scan < "$dir/files" > "$dir/all"
time filter < "$dir/files" > "$dir/candidates"
time scan < "$dir/candidates" > "$dir/matches"
cmp "$dir/all" "$dir/matches"
for f in files candidates matches; do printf '%s ' "$f"; tr -cd '\0' < "$dir/$f" | wc -c; done
