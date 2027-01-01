#!/bin/sh

# where the concord binary lives
#   flash: /usr/bin/concord is the executable itself
#   ram:   flash keeps a gzip copy, /usr/bin/concord is a link into tmpfs
#
# usage: core.sh apply|ensure|install <file>|flash|hash|version|mode

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/space.sh"

fail() {
	log "Core" "$1"
	echo "$1" >&2
	exit 1
}

hash_of() {
	sha256sum "$1" 2>/dev/null | cut -d ' ' -f 1
}

is_ram() {
	[ -L "$CORE_BIN" ] && [ "$(readlink "$CORE_BIN")" = "$CORE_RAM_BIN" ]
}

# decompress the flash copy into tmpfs unless an intact copy is already there
extract() {
	local hash
	hash=$(cat "$CORE_GZ.sha256" 2>/dev/null)
	[ -n "$hash" ] || fail "The compressed core has no checksum."
	[ -x "$CORE_RAM_BIN" ] && [ "$(hash_of "$CORE_RAM_BIN")" = "$hash" ] && return 0
	mkdir -p "${CORE_RAM_BIN%/*}"
	check_space "${CORE_RAM_BIN%/*}" "$(cat "$CORE_GZ.size")" || fail "$SPACE_ERROR"
	if gzip -dc "$CORE_GZ" > "$CORE_RAM_BIN.new" && [ "$(hash_of "$CORE_RAM_BIN.new")" = "$hash" ]; then
		chmod 755 "$CORE_RAM_BIN.new"
		mv -f "$CORE_RAM_BIN.new" "$CORE_RAM_BIN"
	else
		rm -f "$CORE_RAM_BIN.new"
		fail "Cannot decompress the core into RAM."
	fi
}

# tell a waiting update page which step is running
step() {
	[ -n "$CORE_PROGRESS" ] && echo "$1||||" > "$CORE_PROGRESS"
}

# to_ram <executable>: every file is verified before the one in use is replaced
to_ram() {
	local source size hash packed gz_size
	source="$1"
	size=$(wc -c < "$source")
	hash=$(hash_of "$source")
	mkdir -p "${CORE_GZ%/*}" "${CORE_RAM_BIN%/*}"
	# compress once into RAM, then copy the result to flash: compressing is by far the slowest step
	packed="$CORE_RAM_BIN.gz"
	step compress
	gzip -c "$source" > "$packed" || {
		rm -f "$packed"
		fail "Cannot compress the core."
	}
	gz_size=$(wc -c < "$packed")
	check_space "${CORE_GZ%/*}" "$gz_size" "${CORE_RAM_BIN%/*}" "$size" || {
		rm -f "$packed"
		fail "$SPACE_ERROR"
	}
	step write
	cp "$packed" "$CORE_GZ.new" && [ "$(gzip -dc "$CORE_GZ.new" | sha256sum | cut -d ' ' -f 1)" = "$hash" ] || {
		rm -f "$packed" "$CORE_GZ.new"
		fail "Cannot write the compressed core to flash."
	}
	rm -f "$packed"
	cp "$source" "$CORE_RAM_BIN.new" && chmod 755 "$CORE_RAM_BIN.new" && [ "$(hash_of "$CORE_RAM_BIN.new")" = "$hash" ] || {
		rm -f "$CORE_GZ.new" "$CORE_RAM_BIN.new"
		fail "Cannot copy the core into RAM."
	}
	"$CORE_RAM_BIN.new" --version > "$CORE_GZ.version.new" 2>/dev/null
	mv -f "$CORE_GZ.new" "$CORE_GZ"
	mv -f "$CORE_GZ.version.new" "$CORE_GZ.version"
	echo "$hash" > "$CORE_GZ.sha256"
	echo "$size" > "$CORE_GZ.size"
	mv -f "$CORE_RAM_BIN.new" "$CORE_RAM_BIN"
	ln -s -f "$CORE_RAM_BIN" "$CORE_BIN.new" && mv -f "$CORE_BIN.new" "$CORE_BIN" || fail "Cannot link the core."
}

# to_flash <executable>
to_flash() {
	local source hash
	source="$1"
	hash=$(hash_of "$source")
	check_space "${CORE_BIN%/*}" "$(wc -c < "$source")" || fail "$SPACE_ERROR"
	cp "$source" "$CORE_BIN.new" && chmod 755 "$CORE_BIN.new" && [ "$(hash_of "$CORE_BIN.new")" = "$hash" ] || {
		rm -f "$CORE_BIN.new"
		fail "Cannot write the core to flash."
	}
	mv -f "$CORE_BIN.new" "$CORE_BIN"
	rm -f "$CORE_GZ" "$CORE_GZ.sha256" "$CORE_GZ.size" "$CORE_GZ.version" "$CORE_RAM_BIN"
}

configured_mode() {
	local mode
	mode=$(uci -q get nikkic.procd.core_storage)
	[ "$mode" = "flash" ] && echo flash || echo ram
}

# make the files match the configured mode
apply() {
	if [ "$(configured_mode)" = "ram" ]; then
		if is_ram; then
			extract
		elif [ -f "$CORE_BIN" ]; then
			# first switch, or the concord package was upgraded and wrote a new executable
			log "Core" "Move the core to RAM storage."
			[ -e "/rom$CORE_BIN" ] && log "Core" "The core is part of the firmware image, RAM storage will not free any flash."
			to_ram "$CORE_BIN"
		fi
	elif is_ram; then
		log "Core" "Move the core back to flash storage."
		extract
		to_flash "$CORE_RAM_BIN"
	fi
}

prepare_files

case "$1" in
	hash)
		# prints nothing when the stored core is missing or damaged, the record alone does not count
		if is_ram; then
			hash=$(cat "$CORE_GZ.sha256" 2>/dev/null)
			[ -n "$hash" ] && [ "$(gzip -dc "$CORE_GZ" 2>/dev/null | sha256sum | cut -d ' ' -f 1)" = "$hash" ] && echo "$hash"
		elif [ -f "$CORE_BIN" ]; then
			hash_of "$CORE_BIN"
		fi
		exit 0
	;;
	version)
		# never blocks: the status page asks while other work may hold the lock
		if [ -x "$CORE_BIN" ]; then "$CORE_BIN" --version; else cat "$CORE_GZ.version" 2>/dev/null; fi
		exit 0
	;;
	mode)
		is_ram && echo ram || echo flash
		exit 0
	;;
esac

exec 8> "$TEMP_DIR/core.lock"
flock -x 8

case "$1" in
	apply) apply ;;
	ensure) is_ram && extract ;;
	install)
		[ -f "$2" ] || fail "No such file: $2"
		if [ "$(configured_mode)" = "ram" ]; then to_ram "$2"; else to_flash "$2"; fi
	;;
	flash)
		if is_ram; then
			extract
			to_flash "$CORE_RAM_BIN"
		fi
	;;
	*) exit 2 ;;
esac

exit 0
