#!/bin/sh

# shared by the update scripts, source after include.sh

# http proxy of the running core, sets $port and $auth
core_proxy() {
	port=""
	auth=""
	if [ -f "$RUN_PROFILE_PATH" ] && pidof concord > /dev/null 2>&1; then
		port=$(yq -M '.mixed-port // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
		auth=$(yq -M '.authentication[0] // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	fi
	[ "$port" = "0" ] && port=""
}

# one attempt, $1 is "direct" or "proxy", uses the variables of download()
# DOWNLOAD_ROUTE and DOWNLOAD_HEADERS name optional files a caller can watch for progress
attempt() {
	[ -n "$DOWNLOAD_ROUTE" ] && echo "$1" > "$DOWNLOAD_ROUTE"
	rm -f "$output"
	[ -n "$DOWNLOAD_HEADERS" ] && : > "$DOWNLOAD_HEADERS"
	if [ "$1" = "proxy" ]; then
		[ -n "$port" ] || return 1
		curl -s -f -L --max-filesize "$max" --connect-timeout 10 -m "$timeout" -Y 1024 -y 30 -D "${DOWNLOAD_HEADERS:-/dev/null}" -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} -o "$output" "$url"
	else
		curl -s -f -L --max-filesize "$max" --connect-timeout 15 -m "$timeout" -Y 1024 -y 30 -D "${DOWNLOAD_HEADERS:-/dev/null}" -o "$output" "$url"
	fi
}

# download <url> <output file> [max bytes] [timeout seconds]
# accelerator links are requested directly first, a detour through a proxy node only slows them down
# other links go through the running core first (github is often unreachable directly)
# a transfer below 1 KiB/s for 30 seconds is given up, so a fallback is not kept waiting
download() {
	local url output max timeout port auth mirror
	url="$1"
	output="$2"
	max="${3:-52428800}"
	timeout="${4:-300}"
	core_proxy
	mirror=$(uci -q get nikkic.config.core_mirror)
	case "$url" in
		"${mirror%/}"/https://*) attempt direct || attempt proxy ;;
		*) attempt proxy || attempt direct ;;
	esac
}

# set_status <task> <text>
set_status() {
	echo "$2" > "$TEMP_DIR/$1.status"
}
