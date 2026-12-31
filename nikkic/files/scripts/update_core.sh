#!/bin/sh

# install the latest upstream release of the original concord core

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"
. "$SH_DIR/space.sh"

REPO="concord-net/concord"

fail() {
	log "Core Update" "$1"
	set_status "update_core" "failed: $1"
	exit 1
}

prepare_files

exec 9> "$TEMP_DIR/update_core.lock"
flock -n 9 || exit 0

set_status "update_core" "running"

case "$(uname -m)" in
	x86_64) arch="x86_64" ;;
	aarch64) arch="aarch64" ;;
	*) fail "Unsupported architecture: $(uname -m)" ;;
esac

"$CORE_SH" apply 9>&- || fail "Cannot prepare the current core."

work="$TEMP_DIR/core_update"
rm -rf "$work"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work" || fail "Cannot create a temporary directory."

# releases/latest redirects to .../tag/<tag>, without the api rate limit
latest=$(effective_url "https://github.com/$REPO/releases/latest")
tag=$(printf '%s' "${latest##*/tag/}" | sed 's/%2[Bb]/+/g')
printf '%s' "$tag" | grep -q -E '^v[0-9]+(\.[0-9]+)*(\+[0-9]+)?$' || fail "Cannot look up the latest release."

# tag v0.1.1+3 -> file name concord-v0.1.1.3-...
file="concord-$(printf '%s' "$tag" | tr '+' '.')-$arch-unknown-linux-musl"
url="https://github.com/$REPO/releases/download/$(printf '%s' "$tag" | sed 's/+/%2B/g')"

# checksums only ever come from github itself, the mirror is trusted with nothing but bytes to verify
download "$url/SHA256SUMS" "$work/SHA256SUMS" 1048576 || fail "Cannot download the checksums from GitHub."
expected=$(awk -v name="$file" '$2 == name { print $1; exit }' "$work/SHA256SUMS")
[ -n "$expected" ] || fail "$file is not in SHA256SUMS."

if [ "$("$CORE_SH" hash)" = "$expected" ]; then
	log "Core Update" "Already up to date: $tag."
	set_status "update_core" "success"
	exit 0
fi

check_space "$work" 67108864 || fail "$SPACE_ERROR"
log "Core Update" "Download: $tag"
if ! download "$url/$file" "$work/concord" 134217728; then
	mirror=$(uci -q get nikkic.config.core_mirror)
	[ -n "$mirror" ] || fail "Download failed."
	log "Core Update" "Direct download failed, trying the mirror."
	download "$mirror$url/$file" "$work/concord" 134217728 || fail "Download failed."
fi
[ "$(sha256sum "$work/concord" | cut -d ' ' -f 1)" = "$expected" ] || fail "Checksum mismatch."
chmod 755 "$work/concord"
"$work/concord" --version > /dev/null 2>&1 || fail "The new core does not run on this system."
if [ -f "$RUN_PROFILE_PATH" ]; then
	"$work/concord" -t -c "$RUN_PROFILE_PATH" >> "$CORE_LOG_PATH" 2>&1 || fail "The new core rejects the current profile, see the core log."
fi

running=0
[ -f "$STARTED_FLAG_PATH" ] && running=1

# keep the old core in RAM until the new one is known to start
check_space "$work" "$(wc -c < "$CORE_BIN")" || fail "$SPACE_ERROR"
cp "$CORE_BIN" "$work/previous" || fail "Cannot back up the current core."
"$CORE_SH" install "$work/concord" 9>&- || fail "Cannot install the new core, the old one is kept."

if [ "$running" = 1 ]; then
	/etc/init.d/nikkic restart 9>&-
	sleep 5
	if ! pidof concord > /dev/null; then
		"$CORE_SH" install "$work/previous" 9>&-
		/etc/init.d/nikkic restart 9>&-
		fail "The new core did not stay running, the old one is restored."
	fi
fi

log "Core Update" "Update successful: $tag."
set_status "update_core" "success"
