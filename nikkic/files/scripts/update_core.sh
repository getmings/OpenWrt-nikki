#!/bin/sh

# install the latest upstream release of the original concord core
# usage: update_core.sh [check|force]
#   check only reports: "latest <tag>", "available <tag> <current version>",
#   "missing <tag>" or "broken <tag>"
#   force installs even when the core is already up to date

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"
. "$SH_DIR/space.sh"

REPO="concord-net/concord"
RELEASES="https://github.com/$REPO/releases"

task="update_core"
[ "$1" = "check" ] && task="check_core"
[ "$1" = "force" ] && task="reinstall_core"

fail() {
	log "Core Update" "$1"
	set_status "$task" "failed: $1"
	exit 1
}

prepare_files

exec 9> "$TEMP_DIR/update_core.lock"
flock -n 9 || {
	[ "$task" != "update_core" ] && set_status "$task" "failed: Another core update is running."
	exit 0
}

progress="$TEMP_DIR/update_core.progress"
rm -f "$progress"

# set_progress <phase> [downloaded bytes] [total bytes] [route] [link]
set_progress() {
	echo "$1|$2|$3|$4|$5" > "$progress.new" && mv -f "$progress.new" "$progress"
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

# the accelerator first when one is set, github as the fallback
source="direct"
if [ -n "$mirror" ] && fetch_sums "$mirror"; then
	source="mirror"
elif ! fetch_sums ""; then
	fail "Cannot download the checksums from the accelerator or GitHub."
fi
log "Core Update" "Version and checksums from: $source."

# concord-v0.1.1.3-... -> tag v0.1.1+3
version="${file#concord-v}"
version="${version%%-*}"
tag="v$(printf '%s' "$version" | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+)\.([0-9]+)$/\1+\2/')"

# unpack and hash the compressed copy only when the record says it is the latest
installed=$("$CORE_SH" recorded)
[ "$installed" = "$expected" ] && installed=$("$CORE_SH" hash)

if [ "$task" = "check_core" ]; then
	if [ ! -e "$CORE_BIN" ] && [ ! -f "$CORE_GZ" ]; then
		log "Core Update" "No core installed, latest release: $tag."
		set_status "$task" "missing $tag"
		exit 0
	fi
	if [ -z "$installed" ]; then
		log "Core Update" "The installed core is missing or damaged, latest release: $tag."
		set_status "$task" "broken $tag"
		exit 0
	fi
	if [ "$installed" = "$expected" ]; then
		log "Core Update" "Already up to date: $tag."
		set_status "$task" "latest $tag"
		exit 0
	fi
	current=$("$CORE_SH" version 2>/dev/null | grep -o -E '[0-9]+(\.[0-9]+)+(\+[0-9]+)?' | head -n 1)
	log "Core Update" "New release: $tag, installed: ${current:-unknown}."
	set_status "$task" "available $tag ${current:-unknown}"
	exit 0
fi

if [ "$task" = "update_core" ] && [ "$installed" = "$expected" ]; then
	log "Core Update" "Already up to date: $tag."
	set_status "$task" "success"
	exit 0
fi

check_space "$work" 67108864 || fail "$SPACE_ERROR"
log "Core Update" "Download: $tag"
url="$RELEASES/download/$(printf '%s' "$tag" | sed 's/+/%2B/g')/$file"

# size the server announced for the file, empty while unknown
announced_size() {
	cat "$work/headers" 2>/dev/null | tr -d '\r' | awk '
		/^HTTP/ { ok = ($2 == 200); size = "" }
		ok && tolower($1) == "content-length:" { size = $2 }
		END { print size }'
}

# fetch_core <prefix>: the download counts only if it matches the checksum
fetch_core() {
	local link pid start size route shown
	link="$1$url"
	rm -f "$work/concord" "$work/headers" "$work/route"
	log "Core Update" "Download link: $link"
	start=$(date +%s)
	DOWNLOAD_HEADERS="$work/headers" DOWNLOAD_ROUTE="$work/route" download "$link" "$work/concord" 134217728 600 &
	pid=$!
	while kill -0 "$pid" 2>/dev/null; do
		size=$(cat "$work/concord" 2>/dev/null | wc -c)
		# the page names the way and shows the plain github link, without the accelerator prefix
		shown=$(cat "$work/route" 2>/dev/null)
		[ -n "$1" ] && shown="mirror"
		set_progress download "${size:-0}" "$(announced_size)" "$shown" "$url"
		sleep 1
	done
	wait "$pid" || { log "Core Update" "Download from this link failed."; return 1; }
	size=$(wc -c < "$work/concord")
	route=$(cat "$work/route" 2>/dev/null)
	log "Core Update" "Downloaded $((size / 1024)) KiB in $(($(date +%s) - start)) s ($route)."
	[ -n "$1" ] && route="mirror"
	set_progress verify "$size" "$size" "$route" "$url"
	[ "$(sha256sum "$work/concord" | cut -d ' ' -f 1)" = "$expected" ] && return 0
	log "Core Update" "Checksum mismatch."
	return 1
}

# start with whatever just worked for the checksums
if [ "$source" = "mirror" ]; then
	fetch_core "$mirror" || fetch_core "" || fail "Download failed."
elif ! fetch_core ""; then
	[ -n "$mirror" ] && fetch_core "$mirror" || fail "Download failed."
fi
chmod 755 "$work/concord"
"$work/concord" --version > /dev/null 2>&1 || fail "The new core does not run on this system."
running=0
[ -f "$STARTED_FLAG_PATH" ] && running=1
# a first install starts the service when it is enabled
# (a core that did not run counts as none; disabled compressed mode has nothing unpacked, and is not enabled)
if [ "$(uci -q get nikkic.config.enabled)" = 1 ] && ! "$CORE_BIN" --version > /dev/null 2>&1; then
	running=1
fi

set_progress install

start=$(date +%s)
CORE_STOP="$running" CORE_CONSUME=1 CORE_PROGRESS="$progress" "$CORE_SH" install "$work/concord" 9>&- || {
	# bring the service back, it is still there when the install failed before the old core was removed
	[ "$running" = 1 ] && /etc/init.d/nikkic restart 9>&-
	[ "$(uci -q get nikkic.procd.core_storage)" != "tmpfs" ] && [ -x "$CORE_BIN" ] && [ -L "$CORE_BIN" ] && [ ! -f "$CORE_GZ" ] && fail "Cannot write the core to flash, it runs from RAM until reboot."
	fail "Cannot install the new core, run the update again."
}
log "Core Update" "Installed in $(($(date +%s) - start)) s."

if [ "$running" = 1 ]; then
	set_progress restart
	/etc/init.d/nikkic restart 9>&-
fi

log "Core Update" "Update successful: $tag."
set_status "$task" "success"
