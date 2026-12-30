#!/bin/sh

# Update the original upstream Concord core from GitHub Releases with SHA256 verification
# and filesystem-aware space checks for both Flash and RAM storage modes.

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"

CONCORD_REPO="concord-net/concord"
PROXY_PREFIX="https://ghproxy.sectl.cn/"
CORE_BIN_FLASH="/usr/bin/concord"
CORE_STORE_DIR="/usr/libexec/nikkic"
CORE_GZ="$CORE_STORE_DIR/concord.gz"
CORE_REV_FILE="$CORE_STORE_DIR/core-revision"
CORE_SIZE_FILE="$CORE_STORE_DIR/core-size"
CORE_VER_FILE="$CORE_STORE_DIR/core-version"
CORE_BIN_RAM="$TEMP_DIR/concord"

fail() {
	log "Core" "$1"
	set_status "update_core" "failed: $1"
	exit 1
}

# Account for shared filesystems once via df -Pk device grouping.
check_fs_space() {
	local lines="" item dir need
	for item in "$@"; do
		dir="${item%%:*}"
		need="${item#*:}"
		case "$need" in ''|0|*[!0-9]*) continue ;; esac
		while [ ! -d "$dir" ] && [ "$dir" != "/" ] && [ -n "$dir" ]; do
			dir=$(dirname "$dir")
		done
		[ -d "$dir" ] || dir="/"
		lines="$lines
$(df -Pk "$dir" 2>/dev/null | awk -v d="$dir" -v n="$need" 'NR == 2 {print $1, $4, n, d}')"
	done
	[ -n "$(echo "$lines" | tr -d '[:space:]')" ] || return 0
	echo "$lines" | awk '
		NF == 0 { next }
		NF < 4 || $2 !~ /^[0-9]+$/ { bad = 1; next }
		{
			dev = $1; avail = $2 + 0; req = $3 + 0; label = $4
			need[dev] += req
			if (!(dev in name)) name[dev] = label
			if (!(dev in free) || avail < free[dev]) free[dev] = avail
		}
		END {
			if (bad) {
				print "Cannot determine free space."
				exit 1
			}
			for (dev in need) {
				if (free[dev] < need[dev]) {
					printf "Insufficient free space in %s (need %d KiB, available %d KiB).\n", name[dev], need[dev], free[dev]
					exit 1
				}
			}
		}
	'
}

prepare_files

exec 9> "$TEMP_DIR/update_core.lock"
flock -n 9 || exit 0

set_status "update_core" "running"

arch=$(uname -m)
case "$arch" in
	x86_64|aarch64) ;;
	*) fail "Unsupported architecture for upstream Concord release: $arch" ;;
esac

storage=$(uci -q get nikkic.procd.core_storage)
case "$storage" in
	flash|ram) ;;
	*) storage="flash" ;;
esac

# Look up latest release tag via redirect (avoids GitHub API rate limits)
latest_url="https://github.com/$CONCORD_REPO/releases/latest"
log "Core" "Checking latest Concord release..."
eff_url=""
port=""
auth=""
if [ -f "$RUN_PROFILE_PATH" ]; then
	port=$(yq -M '.mixed-port // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	auth=$(yq -M '.authentication[0] // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
fi
if [ -n "$port" ] && [ "$port" != "0" ]; then
	eff_url=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 10 -m 30 -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} "$latest_url" 2>/dev/null)
fi
if [ -z "$eff_url" ] || [ "$eff_url" = "$latest_url" ]; then
	eff_url=$(curl -fsSL -o /dev/null -w '%{url_effective}' --connect-timeout 10 -m 30 "$latest_url" 2>/dev/null)
fi
tag=$(printf '%s' "${eff_url##*/tag/}" | tr -d '\r' | sed 's/%2[Bb]/+/g')
case "$tag" in
	v[0-9]*) ;;
	*) fail "Cannot determine the latest Concord release tag." ;;
esac

pkg_ver=$(printf '%s' "$tag" | sed 's/^v//; s/+/./g')
tag_enc=$(printf '%s' "$tag" | sed 's/+/%2B/g')
asset="concord-v${pkg_ver}-${arch}-unknown-linux-musl"
base_url="https://github.com/$CONCORD_REPO/releases/download/$tag_enc"

cur_ver=$("$CORE_SH" -v 2>/dev/null || :)
log "Core" "Latest tag: $tag (current: ${cur_ver:-unknown}, storage: $storage)."

work=$(mktemp -d "${TMP_DIR:-/tmp}/nikkic-core-update.XXXXXX") || fail "Cannot create temporary directory."
trap 'rm -rf "$work"' EXIT

# Download SHA256SUMS (running core proxy -> ghproxy -> direct)
if ! download "$base_url/SHA256SUMS" "$work/SHA256SUMS"; then
	curl -s -f -L --connect-timeout 15 -m 60 -o "$work/SHA256SUMS" "${PROXY_PREFIX}${base_url}/SHA256SUMS" || fail "Failed to download SHA256SUMS."
fi

expected_sha=$(awk -v name="$asset" '$2 == name { print $1; exit }' "$work/SHA256SUMS")
[ -n "$expected_sha" ] || fail "Asset $asset not found in SHA256SUMS."

# Pre-check staging space in /tmp (reserve 32 MiB minimum for download)
err=$(check_fs_space "${work}:32768") || fail "$err"

log "Core" "Downloading $asset..."
if ! download "$base_url/$asset" "$work/$asset"; then
	curl -s -f -L --connect-timeout 15 -m 300 --retry 1 -o "$work/$asset" "${PROXY_PREFIX}${base_url}/${asset}" || fail "Failed to download $asset."
fi

actual_sha=$(sha256sum "$work/$asset" | awk '{print $1}')
[ "$actual_sha" = "$expected_sha" ] || fail "SHA256 checksum mismatch for $asset."

chmod 755 "$work/$asset"
new_ver=$("$work/$asset" --version 2>/dev/null) || fail "Downloaded binary failed to run --version."
new_size=$(wc -c < "$work/$asset")
new_kb=$(( (new_size + 1023) / 1024 ))

# Filesystem-aware space check for target storage mode
mkdir -p "$CORE_STORE_DIR"
if [ "$storage" = "ram" ]; then
	gzip -c "$work/$asset" > "$work/concord.gz" || fail "Failed to compress new Concord binary."
	gz_size=$(wc -c < "$work/concord.gz")
	gz_kb=$(( (gz_size + 1023) / 1024 ))
	err=$(check_fs_space \
		"$CORE_STORE_DIR:$((gz_kb + 2048))" \
		"$TEMP_DIR:$((new_kb + 2048))") || fail "$err"
	# Verify compressed archive integrity before replacing
	[ "$(gzip -dc "$work/concord.gz" | sha256sum | awk '{print $1}')" = "$actual_sha" ] || fail "Compressed binary verification failed."
	mv -f "$work/concord.gz" "$CORE_GZ.new" && chmod 600 "$CORE_GZ.new" && mv -f "$CORE_GZ.new" "$CORE_GZ" || fail "Failed to install compressed core."
	cp -f "$work/$asset" "$CORE_BIN_RAM.new" && chmod 700 "$CORE_BIN_RAM.new" && mv -f "$CORE_BIN_RAM.new" "$CORE_BIN_RAM" || fail "Failed to stage core in RAM."
	rm -f "$CORE_BIN_FLASH"
else
	err=$(check_fs_space "${CORE_BIN_FLASH%/*}:$((new_kb + 2048))") || fail "$err"
	cp -f "$work/$asset" "$CORE_BIN_FLASH.new" && chmod 755 "$CORE_BIN_FLASH.new" && mv -f "$CORE_BIN_FLASH.new" "$CORE_BIN_FLASH" || fail "Failed to install core to flash."
	rm -f "$CORE_GZ" "$CORE_BIN_RAM"
fi

printf '%s\n' "$actual_sha" > "$CORE_REV_FILE"
printf '%s\n' "$new_size" > "$CORE_SIZE_FILE"
printf '%s\n' "$new_ver" > "$CORE_VER_FILE"

log "Core" "Updated Concord core to $new_ver ($tag)."

# Restart service if it was running
if [ -f "$STARTED_FLAG_PATH" ]; then
	log "Core" "Restarting service to apply updated core..."
	/etc/init.d/nikkic restart > /dev/null 2>&1 || log "Core" "Service restart returned non-zero."
fi

set_status "update_core" "success"
