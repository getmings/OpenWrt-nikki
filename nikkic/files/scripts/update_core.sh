#!/bin/sh

# install the latest upstream release of the original concord core
# usage: update_core.sh [check]
#   check only reports: "latest <tag>" or "available <tag> <current version>"

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"
. "$SH_DIR/space.sh"

REPO="concord-net/concord"
RELEASES="https://github.com/$REPO/releases"

task="update_core"
[ "$1" = "check" ] && task="check_core"

fail() {
	log "Core Update" "$1"
	set_status "$task" "failed: $1"
	exit 1
}

prepare_files

exec 9> "$TEMP_DIR/update_core.lock"
flock -n 9 || {
	[ "$task" = "check_core" ] && set_status "$task" "failed: Another core update is running."
	exit 0
}

set_status "$task" "running"

case "$(uname -m)" in
	x86_64) arch="x86_64" ;;
	aarch64) arch="aarch64" ;;
	*) fail "Unsupported architecture: $(uname -m)" ;;
esac

work="$TEMP_DIR/core_update"
rm -rf "$work"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work" || fail "Cannot create a temporary directory."

mirror=$(uci -q get nikkic.config.core_mirror)
[ -n "$mirror" ] && mirror="${mirror%/}/"

# fetch_sums <prefix>: sets $file and $expected from the latest release
# the file names carry the version, so no separate (unproxied) lookup is needed
fetch_sums() {
	local line
	download "$1$RELEASES/latest/download/SHA256SUMS" "$work/SHA256SUMS" 1048576 45 || return 1
	line=$(tr -d '\r' < "$work/SHA256SUMS" | grep -E "^[0-9a-f]{64} +concord-v[0-9]+(\.[0-9]+){2,3}-$arch-unknown-linux-musl\$" | head -n 1)
	[ -n "$line" ] || return 1
	expected="${line%% *}"
	file="${line##* }"
}

# github first; the mirror only when github cannot be reached
source=""
if ! fetch_sums ""; then
	[ -n "$mirror" ] || fail "Cannot download the checksums from GitHub, set a GitHub accelerator prefix."
	log "Core Update" "GitHub is unreachable, using the accelerator for the version and checksums."
	fetch_sums "$mirror" || fail "Cannot download the checksums from GitHub or the accelerator."
	source="mirror"
fi

# concord-v0.1.1.3-... -> tag v0.1.1+3
version="${file#concord-v}"
version="${version%%-*}"
tag="v$(printf '%s' "$version" | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)$/\1+\2/')"

if [ "$("$CORE_SH" hash)" = "$expected" ]; then
	log "Core Update" "Already up to date: $tag."
	set_status "$task" "latest $tag"
	exit 0
fi

if [ "$task" = "check_core" ]; then
	current=$("$CORE_SH" version 2>/dev/null | grep -o -E '[0-9]+(\.[0-9]+)+(\+[0-9]+)?' | head -n 1)
	log "Core Update" "New release: $tag, installed: ${current:-unknown}."
	set_status "$task" "available $tag ${current:-unknown}"
	exit 0
fi

"$CORE_SH" apply 9>&- || fail "Cannot prepare the current core."

check_space "$work" 67108864 || fail "$SPACE_ERROR"
log "Core Update" "Download: $tag"
url="$RELEASES/download/$(printf '%s' "$tag" | sed 's/+/%2B/g')/$file"

# fetch_core <prefix>: the download counts only if it matches the checksum
fetch_core() {
	download "$1$url" "$work/concord" 134217728 || return 1
	[ "$(sha256sum "$work/concord" | cut -d ' ' -f 1)" = "$expected" ] && return 0
	log "Core Update" "Checksum mismatch."
	return 1
}

# start with whatever just worked for the checksums
if [ "$source" = "mirror" ]; then
	fetch_core "$mirror" || fetch_core "" || fail "Download failed."
elif ! fetch_core ""; then
	[ -n "$mirror" ] || fail "Download failed."
	log "Core Update" "Direct download failed, trying the accelerator."
	fetch_core "$mirror" || fail "Download failed."
fi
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
