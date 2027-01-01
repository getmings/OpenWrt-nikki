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

# bytes that removing a file gives back, a file that is part of the firmware gives none
freed() {
	if [ -f "$1" ] && [ ! -L "$1" ] && [ ! -e "/rom$1" ]; then wc -c < "$1"; else echo 0; fi
}

# flash never holds an old and a new core: the old one goes before the new one is written
# CORE_STOP=1 stops the service first, a running program keeps its space
remove_old() {
	if [ "$CORE_STOP" = 1 ]; then
		/etc/init.d/nikkic stop 8>&-
		local i=0
		while pidof concord > /dev/null 2>&1 && [ "$i" -lt 10 ]; do
			sleep 1
			i=$((i + 1))
		done
	fi
	rm -f "$CORE_BIN" "$CORE_GZ" "$CORE_GZ.sha256" "$CORE_GZ.size" "$CORE_GZ.version" "$CORE_RAM_BIN"
	sync
}

# to_ram <executable>
# CORE_CONSUME=1 drops the source once it is compressed, to save RAM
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
	[ "$CORE_CONSUME" = 1 ] && rm -f "$source"
	gz_size=$(wc -c < "$packed")
	# checked before anything is removed, counting what the old core gives back
	check_space "${CORE_GZ%/*}" "$gz_size" "${CORE_GZ%/*}" "-$(freed "$CORE_GZ")" "${CORE_GZ%/*}" "-$(freed "$CORE_BIN")" \
		"${CORE_RAM_BIN%/*}" "$size" "${CORE_RAM_BIN%/*}" "-$(freed "$CORE_RAM_BIN")" || {
		rm -f "$packed"
		fail "$SPACE_ERROR"
	}
	step write
	remove_old
	# unpack what was written to flash and run it
	cp "$packed" "$CORE_GZ" && gzip -dc "$CORE_GZ" > "$CORE_RAM_BIN" && chmod 755 "$CORE_RAM_BIN" && "$CORE_RAM_BIN" --version > "$CORE_GZ.version" 2>/dev/null || {
		rm -f "$packed" "$CORE_GZ" "$CORE_GZ.version" "$CORE_RAM_BIN"
		fail "The core written to flash does not run."
	}
	rm -f "$packed"
	echo "$hash" > "$CORE_GZ.sha256"
	echo "$size" > "$CORE_GZ.size"
	ln -s -f "$CORE_RAM_BIN" "$CORE_BIN" || fail "Cannot link the core."
}

# to_flash <executable>, the source has to be in RAM
to_flash() {
	local source
	source="$1"
	check_space "${CORE_BIN%/*}" "$(wc -c < "$source")" "${CORE_BIN%/*}" "-$(freed "$CORE_BIN")" "${CORE_BIN%/*}" "-$(freed "$CORE_GZ")" || fail "$SPACE_ERROR"
	step write
	# the source may be the copy in RAM that remove_old deletes
	if [ "$source" = "$CORE_RAM_BIN" ]; then
		mv -f "$source" "$source.keep" || fail "Cannot keep the core in RAM."
		source="$source.keep"
	fi
	remove_old
	cp "$source" "$CORE_BIN" && chmod 755 "$CORE_BIN" && "$CORE_BIN" --version > /dev/null 2>&1 || {
		rm -f "$CORE_BIN"
		fail "The core written to flash does not run."
	}
	rm -f "$CORE_RAM_BIN.keep"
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
