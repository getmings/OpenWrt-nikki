#!/bin/sh

# download the core when the service is enabled but there is none,
# e.g. after a reboot with the core kept in RAM only

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

exec 7> "$TEMP_DIR/auto_core.lock"
flock -n 7 || exit 0

# the network may not be up yet right after boot: retry, but start no new attempt after 3 minutes
# uptime, not date: the clock of a router jumps when it is synchronized
uptime_s() {
	cut -d . -f 1 /proc/uptime
}
end=$(($(uptime_s) + 180))
while [ "$(uptime_s)" -lt "$end" ]; do
	[ "$(uci -q get nikkic.config.enabled)" = 1 ] || exit 0
	"$CORE_BIN" --version > /dev/null 2>&1 && exit 0
	log "Core Update" "No core, download it automatically."
	/etc/init.d/nikkic update_core 7>&-
	"$CORE_BIN" --version > /dev/null 2>&1 && exit 0
	sleep 15
done
log "Core Update" "Automatic download failed, use Update Core."
