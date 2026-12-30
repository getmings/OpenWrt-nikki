#!/bin/sh

# Manage Concord core storage mode (flash vs ram) for the original upstream binary.
# flash: run /usr/bin/concord directly.
# ram:   store gzip payload in /usr/libexec/nikkic/concord.gz and extract to /var/run/nikkic/concord.

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

CORE_BIN_FLASH="/usr/bin/concord"
CORE_STORE_DIR="/usr/libexec/nikkic"
CORE_GZ="$CORE_STORE_DIR/concord.gz"
CORE_REV_FILE="$CORE_STORE_DIR/core-revision"
CORE_SIZE_FILE="$CORE_STORE_DIR/core-size"
CORE_VER_FILE="$CORE_STORE_DIR/core-version"
CORE_BIN_RAM="$TEMP_DIR/concord"
CORE_LOCK="$TEMP_DIR/core.lock"

# Account for shared filesystems once via df -Pk device grouping.
# Usage: check_fs_space <dir1:need_kb1> [<dir2:need_kb2> ...]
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

sha256_of() {
	sha256sum "$1" | awk '{print $1}'
}

gzip_sha256_of() {
	gzip -dc "$1" | sha256sum | awk '{print $1}'
}

current_storage() {
	if [ -x "$CORE_BIN_FLASH" ]; then
		echo "flash"
	elif [ -s "$CORE_GZ" ]; then
		echo "ram"
	else
		echo "missing"
	fi
}

cleanup_legacy_tsnet() {
	local f
	for f in /usr/lib/nikkic/libconcord_tsnet-*.so /usr/libexec/nikkic/libconcord_tsnet-*.so /usr/lib/libconcord_tsnet-*.so; do
		if [ -e "$f" ]; then
			rm -f "$f" 2>/dev/null || :
			log "Core" "Removed legacy tailscale library: $f"
		fi
	done
}

# Ensure core is stored according to target mode and ready to execute.
# Prints the runnable binary path to stdout.
ensure_core() {
	local target storage rev size gz_bytes tmp err
	target="${1:-$(uci -q get nikkic.procd.core_storage)}"
	case "$target" in
		flash|ram) ;;
		*) target="flash" ;;
	esac

	prepare_files
	mkdir -p "$CORE_STORE_DIR"

	exec 9> "$CORE_LOCK"
	flock -x 9

	storage=$(current_storage)
	if [ "$storage" = "missing" ]; then
		echo "Concord core binary not found." >&2
		flock -u 9
		exec 9>&-
		return 1
	fi

	if [ "$target" = "flash" ]; then
		if [ "$storage" = "ram" ]; then
			size=$(cat "$CORE_SIZE_FILE" 2>/dev/null || echo 0)
			case "$size" in ''|0|*[!0-9]*) size=$(gzip -l "$CORE_GZ" 2>/dev/null | awk 'NR==2 {print $2}') ;; esac
			case "$size" in ''|0|*[!0-9]*) size=0 ;; esac
			err=$(check_fs_space "${CORE_BIN_FLASH%/*}:$(( (size + 1023) / 1024 + 2048 ))") || {
				echo "$err" >&2
				flock -u 9
				exec 9>&-
				return 1
			}
			tmp=$(mktemp "${CORE_BIN_FLASH}.XXXXXX") || {
				echo "Cannot create temporary file in ${CORE_BIN_FLASH%/*}." >&2
				flock -u 9
				exec 9>&-
				return 1
			}
			if ! gzip -dc "$CORE_GZ" > "$tmp"; then
				rm -f "$tmp"
				echo "Failed to decompress Concord core." >&2
				flock -u 9
				exec 9>&-
				return 1
			fi
			rev=$(cat "$CORE_REV_FILE" 2>/dev/null || :)
			if [ -n "$rev" ] && [ "$(sha256_of "$tmp")" != "$rev" ]; then
				rm -f "$tmp"
				echo "Decompressed Concord core checksum mismatch." >&2
				flock -u 9
				exec 9>&-
				return 1
			fi
			chmod 755 "$tmp"
			mv -f "$tmp" "$CORE_BIN_FLASH" || {
				rm -f "$tmp"
				echo "Failed to restore Concord core to flash." >&2
				flock -u 9
				exec 9>&-
				return 1
			}
			rm -f "$CORE_GZ" "$CORE_BIN_RAM"
			log "Core" "Switched core storage to flash."
		fi
		flock -u 9
		exec 9>&-
		printf '%s\n' "$CORE_BIN_FLASH"
		return 0
	fi

	# target = ram
	if [ "$storage" = "flash" ]; then
		rev=$(sha256_of "$CORE_BIN_FLASH")
		size=$(wc -c < "$CORE_BIN_FLASH")
		gz_bytes=$(gzip -c "$CORE_BIN_FLASH" | wc -c)
		[ "$gz_bytes" -gt 0 ] || {
			echo "Failed to compress Concord core." >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		err=$(check_fs_space \
			"$CORE_STORE_DIR:$(( (gz_bytes + 1023) / 1024 + 2048 ))" \
			"$TEMP_DIR:$(( (size + 1023) / 1024 + 2048 ))") || {
			echo "$err" >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		# Stage compressed copy on flash and verify before removing flash executable.
		tmp=$(mktemp "$CORE_GZ.XXXXXX") || {
			echo "Cannot create temporary file in $CORE_STORE_DIR." >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		if ! gzip -c "$CORE_BIN_FLASH" > "$tmp" || [ "$(gzip_sha256_of "$tmp")" != "$rev" ]; then
			rm -f "$tmp"
			echo "Compressed Concord core verification failed." >&2
			flock -u 9
			exec 9>&-
			return 1
		fi
		chmod 600 "$tmp"
		mv -f "$tmp" "$CORE_GZ" || {
			rm -f "$tmp"
			echo "Failed to store compressed Concord core." >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		printf '%s\n' "$rev" > "$CORE_REV_FILE"
		printf '%s\n' "$size" > "$CORE_SIZE_FILE"
		"$CORE_BIN_FLASH" --version > "$CORE_VER_FILE" 2>/dev/null || :

		# Copy executable to RAM
		tmp=$(mktemp "$CORE_BIN_RAM.XXXXXX") || {
			echo "Cannot create temporary file in $TEMP_DIR." >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		if ! cp "$CORE_BIN_FLASH" "$tmp" || [ "$(sha256_of "$tmp")" != "$rev" ]; then
			rm -f "$tmp"
			echo "Failed to copy Concord core to RAM." >&2
			flock -u 9
			exec 9>&-
			return 1
		fi
		chmod 700 "$tmp"
		mv -f "$tmp" "$CORE_BIN_RAM" || {
			rm -f "$tmp"
			echo "Failed to move Concord core into RAM." >&2
			flock -u 9
			exec 9>&-
			return 1
		}
		rm -f "$CORE_BIN_FLASH"
		log "Core" "Switched core storage to RAM."
	else
		# Already stored as gzip payload in RAM mode; verify/extract runnable binary.
		rev=$(cat "$CORE_REV_FILE" 2>/dev/null || :)
		if [ ! -x "$CORE_BIN_RAM" ] || { [ -n "$rev" ] && [ "$(sha256_of "$CORE_BIN_RAM")" != "$rev" ]; }; then
			size=$(cat "$CORE_SIZE_FILE" 2>/dev/null || echo 0)
			case "$size" in ''|0|*[!0-9]*) size=$(gzip -l "$CORE_GZ" 2>/dev/null | awk 'NR==2 {print $2}') ;; esac
			case "$size" in ''|0|*[!0-9]*) size=0 ;; esac
			err=$(check_fs_space "$TEMP_DIR:$(( (size + 1023) / 1024 + 2048 ))") || {
				echo "$err" >&2
				flock -u 9
				exec 9>&-
				return 1
			}
			tmp=$(mktemp "$CORE_BIN_RAM.XXXXXX") || {
				echo "Cannot create temporary file in $TEMP_DIR." >&2
				flock -u 9
				exec 9>&-
				return 1
			}
			if ! gzip -dc "$CORE_GZ" > "$tmp"; then
				rm -f "$tmp"
				echo "Failed to extract Concord core to RAM." >&2
				flock -u 9
				exec 9>&-
				return 1
			fi
			if [ -n "$rev" ] && [ "$(sha256_of "$tmp")" != "$rev" ]; then
				rm -f "$tmp"
				echo "Extracted Concord core checksum mismatch." >&2
				flock -u 9
				exec 9>&-
				return 1
			fi
			chmod 700 "$tmp"
			mv -f "$tmp" "$CORE_BIN_RAM" || {
				rm -f "$tmp"
				echo "Failed to install Concord core into RAM." >&2
				flock -u 9
				exec 9>&-
				return 1
			}
		fi
	fi

	flock -u 9
	exec 9>&-
	printf '%s\n' "$CORE_BIN_RAM"
	return 0
}

core_version() {
	if [ -x "$CORE_BIN_FLASH" ]; then
		"$CORE_BIN_FLASH" --version 2>/dev/null
	elif [ -x "$CORE_BIN_RAM" ]; then
		"$CORE_BIN_RAM" --version 2>/dev/null
	elif [ -s "$CORE_VER_FILE" ]; then
		cat "$CORE_VER_FILE"
	fi
}

case "${1:-path}" in
	-v|--version)
		core_version
		;;
	--path)
		ensure_core
		;;
	--set-storage)
		ensure_core "${2:-flash}" > /dev/null
		;;
	--cleanup-legacy)
		cleanup_legacy_tsnet
		;;
	--storage)
		current_storage
		;;
	-t)
		bin=$(ensure_core) || exit 1
		shift
		exec "$bin" -t "$@"
		;;
	*)
		bin=$(ensure_core) || exit 1
		exec "$bin" "$@"
		;;
esac
