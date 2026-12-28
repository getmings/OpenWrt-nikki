#!/bin/sh
# usage: fetch.sh <release url> <file name> <download dir>
# Downloads a release file and checks it against the release's SHA256SUMS.
set -e

url="$1"
file="$2"
dir="$3"

get() {
	if command -v curl > /dev/null 2>&1; then
		curl -fsSL --retry 3 -o "$2" "$1"
	else
		wget -q -t 3 -O "$2" "$1"
	fi
}

mkdir -p "$dir"
cd "$dir"

get "$url/SHA256SUMS" SHA256SUMS
awk -v name="$file" '$2 == name' SHA256SUMS > "$file.sha256"
[ -s "$file.sha256" ] || { echo "concord: $file is not in SHA256SUMS" >&2; exit 1; }

# already downloaded and intact
sha256sum -c "$file.sha256" > /dev/null 2>&1 && exit 0

get "$url/$file" "$file"
sha256sum -c "$file.sha256"
