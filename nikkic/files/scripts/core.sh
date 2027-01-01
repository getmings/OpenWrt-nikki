#!/bin/sh

# where the concord binary lives
#   flash:      /usr/bin/concord is the executable itself (default)
#   compressed: flash keeps a gzip copy, /usr/bin/concord is a link into tmpfs
#   tmpfs:      nothing on flash but that link, the core is gone after a reboot
#
# usage: core.sh apply|install <file>|flash|clear|release|pending|hash|recorded|version|mode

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

is_linked() {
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
		wait_core_exit
	fi
	rm -f "$CORE_BIN" "$CORE_GZ" "$CORE_GZ.sha256" "$CORE_GZ.size" "$CORE_GZ.version" "$CORE_RAM_BIN"
	sync
}

# run_from_ram <verified executable in RAM>: what is left when writing to flash failed
run_from_ram() {
	[ "$1" = "$CORE_RAM_BIN" ] || mv -f "$1" "$CORE_RAM_BIN" || return 1
	chmod 755 "$CORE_RAM_BIN" && "$CORE_RAM_BIN" --version > /dev/null 2>&1 || return 1
	rm -f "$CORE_BIN" "$CORE_GZ" "$CORE_GZ.sha256" "$CORE_GZ.size" "$CORE_GZ.version"
	ln -s -f "$CORE_RAM_BIN" "$CORE_BIN" || return 1
	log "Core" "The core runs from RAM until it can be written to flash, it is lost on reboot."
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
		rm -f "$CORE_GZ" "$CORE_GZ.version"
		gzip -dc "$packed" > "$CORE_RAM_BIN" && run_from_ram "$CORE_RAM_BIN" || rm -f "$CORE_RAM_BIN"
		rm -f "$packed"
		fail "Cannot write the core to flash."
	}
	rm -f "$packed"
	echo "$size" > "$CORE_GZ.size"
	# written last: its presence says the copy is complete
	echo "$hash" > "$CORE_GZ.sha256"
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
	mkdir -p "${CORE_RAM_BIN%/*}"
	remove_old
	cp "$source" "$CORE_BIN" && chmod 755 "$CORE_BIN" && "$CORE_BIN" --version > /dev/null 2>&1 || {
		rm -f "$CORE_BIN"
		run_from_ram "$source"
		fail "Cannot write the core to flash."
	}
	rm -f "$CORE_RAM_BIN.keep"
}

# to_tmpfs <executable>, the flash copies are removed once the one in RAM runs
to_tmpfs() {
	local source
	source="$1"
	mkdir -p "${CORE_RAM_BIN%/*}"
	if [ "$source" != "$CORE_RAM_BIN" ]; then
		if [ "$CORE_CONSUME" = 1 ]; then
			# the download is already in RAM
			mv -f "$source" "$CORE_RAM_BIN.new" || fail "Cannot move the core."
		else
			check_space "${CORE_RAM_BIN%/*}" "$(wc -c < "$source")" || fail "$SPACE_ERROR"
			cp "$source" "$CORE_RAM_BIN.new" || fail "Cannot copy the core into RAM."
		fi
		chmod 755 "$CORE_RAM_BIN.new" && "$CORE_RAM_BIN.new" --version > /dev/null 2>&1 || {
			rm -f "$CORE_RAM_BIN.new"
			fail "The core does not run."
		}
		mv -f "$CORE_RAM_BIN.new" "$CORE_RAM_BIN"
	fi
	rm -f "$CORE_BIN" "$CORE_GZ" "$CORE_GZ.sha256" "$CORE_GZ.size" "$CORE_GZ.version"
	ln -s -f "$CORE_RAM_BIN" "$CORE_BIN" || fail "Cannot link the core."
}

configured_mode() {
	case "$(uci -q get nikkic.procd.core_storage)" in
		# ram is the former name of compressed
		compressed|ram) echo compressed ;;
		tmpfs) echo tmpfs ;;
		*) echo flash ;;
	esac
}

enabled() {
	[ "$(uci -q get nikkic.config.enabled)" = 1 ]
}

# what it takes to make the files match the configured mode, prints nothing when they do
plan() {
	case "$(configured_mode)" in
		compressed)
			if is_linked && [ -f "$CORE_GZ" ]; then echo unpack
			elif [ -f "$CORE_BIN" ]; then echo compress
			fi
		;;
		tmpfs)
			if is_linked; then
				[ -f "$CORE_GZ" ] && echo drop_gz
			elif [ -f "$CORE_BIN" ] && [ ! -e "/rom$CORE_BIN" ]; then
				# a core that is part of the firmware stays, removing it frees nothing
				echo to_tmpfs
			fi
		;;
		*)
			is_linked && { [ -f "$CORE_GZ" ] || [ -f "$CORE_RAM_BIN" ]; } && echo to_flash
		;;
	esac
}

apply() {
	case "$(plan)" in
		unpack)
			# nothing to unpack while disabled
			if enabled; then extract; fi
		;;
		compress)
			log "Core" "Compress the core."
			[ -e "/rom$CORE_BIN" ] && log "Core" "The core is part of the firmware image, compressing will not free any flash."
			to_ram "$CORE_BIN"
		;;
		drop_gz)
			log "Core" "Move the core to RAM only."
			extract
			to_tmpfs "$CORE_RAM_BIN"
		;;
		to_tmpfs)
			log "Core" "Move the core to RAM only."
			to_tmpfs "$CORE_BIN"
		;;
		to_flash)
			if [ -f "$CORE_GZ" ]; then extract; fi
			log "Core" "Move the core back to flash storage."
			to_flash "$CORE_RAM_BIN"
		;;
	esac
}

# optional in compressed mode: hold nothing in RAM while disabled, only with a complete copy on flash
release() {
	[ "$(configured_mode)" = "compressed" ] && [ "$(uci -q get nikkic.procd.release_core)" = 1 ] && ! enabled && is_linked && [ -f "$CORE_GZ.sha256" ] && rm -f "$CORE_RAM_BIN"
	return 0
}

prepare_files

case "$1" in
	hash)
		# prints nothing when the stored core is missing or damaged, the record alone does not count
		if is_linked && [ -f "$CORE_GZ" ]; then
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
	pending)
		# succeeds when apply is going to move the core
		case "$(plan)" in
			''|unpack) exit 1 ;;
		esac
		exit 0
	;;
	recorded)
		# the checksum noted for the compressed copy, without unpacking it
		if is_linked && [ -f "$CORE_GZ" ]; then cat "$CORE_GZ.sha256" 2>/dev/null
		elif [ -f "$CORE_BIN" ]; then hash_of "$CORE_BIN"
		fi
		exit 0
	;;
	mode)
		is_linked && echo ram || echo flash
		exit 0
	;;
esac

exec 8> "$TEMP_DIR/core.lock"
flock -x 8

case "$1" in
	apply) apply ;;
	install)
		[ -f "$2" ] || fail "No such file: $2"
		case "$(configured_mode)" in
			compressed) to_ram "$2" ;;
			tmpfs) to_tmpfs "$2" ;;
			*) to_flash "$2" ;;
		esac
		release
	;;
	flash)
		if is_linked; then
			[ -f "$CORE_GZ" ] && extract
			[ -f "$CORE_RAM_BIN" ] && to_flash "$CORE_RAM_BIN"
		fi
	;;
	release) release ;;
	clear)
		# a running program keeps its memory, deleting the file would free nothing
		pidof concord > /dev/null 2>&1 && exit 3
		rm -f "$CORE_RAM_BIN" "$CORE_RAM_BIN.new" "$CORE_RAM_BIN.gz" "$CORE_RAM_BIN.keep"
	;;
	*) exit 2 ;;
esac

exit 0
