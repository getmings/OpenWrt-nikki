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

# download <url> <output file> [max bytes] [timeout seconds]
# goes through the running core first (github is often unreachable directly), then directly
# a transfer below 1 KiB/s for 30 seconds is given up, so a fallback is not kept waiting
download() {
	local url output max timeout port auth
	url="$1"
	output="$2"
	max="${3:-52428800}"
	timeout="${4:-300}"
	core_proxy
	if [ -n "$port" ]; then
		if curl -s -f -L --max-filesize "$max" --connect-timeout 10 -m "$timeout" -Y 1024 -y 30 -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} -o "$output" "$url"; then
			return 0
		fi
	fi
	curl -s -f -L --max-filesize "$max" --connect-timeout 15 -m "$timeout" -Y 1024 -y 30 -o "$output" "$url"
}

# set_status <task> <text>
set_status() {
	echo "$2" > "$TEMP_DIR/$1.status"
}
