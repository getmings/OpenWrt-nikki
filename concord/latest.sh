#!/bin/sh
# usage: latest.sh <owner/repo> <cache file>
# Prints the tag of the latest release. Uses the redirect of releases/latest,
# which is not subject to the GitHub API rate limit.

repo="$1"
cache="$2"
# used only when the first ever lookup fails
fallback="v0.1.1+3"

# reuse a recent answer so that one build sees one version
if [ -n "$(find "$cache" -mmin -60 2>/dev/null)" ]; then
	cat "$cache"
	exit 0
fi

page="https://github.com/$repo/releases/latest"
url=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 10 -m 30 "$page" 2>/dev/null)
[ -n "$url" ] || url=$(wget -S --spider -T 30 "$page" 2>&1 | sed -n 's/^ *Location: *\([^ ]*\).*/\1/p' | tail -n 1)
tag=$(printf '%s' "${url##*/tag/}" | tr -d '\r' | sed 's/%2[Bb]/+/g')

case "$tag" in
	v[0-9]*)
		mkdir -p "$(dirname "$cache")" && printf '%s\n' "$tag" > "$cache"
		;;
	*)
		tag=$(cat "$cache" 2>/dev/null)
		echo "concord: cannot look up the latest release, using ${tag:-$fallback}" >&2
		;;
esac
printf '%s\n' "${tag:-$fallback}"
