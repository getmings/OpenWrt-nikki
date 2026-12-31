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

# download <url> <output file> [max bytes]
# goes through the running core first (github is often unreachable directly), then directly
download() {
	local url output max port auth
	url="$1"
	output="$2"
	max="${3:-52428800}"
	core_proxy
	if [ -n "$port" ]; then
		if curl -s -f -L --max-filesize "$max" --connect-timeout 10 -m 300 -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} -o "$output" "$url"; then
			return 0
		fi
	fi
	curl -s -f -L --max-filesize "$max" --connect-timeout 15 -m 300 --retry 1 -o "$output" "$url"
}

# effective_url <url>: where redirects end up
effective_url() {
	local port auth
	core_proxy
	if [ -n "$port" ]; then
		curl -s -f -L --connect-timeout 10 -m 30 -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} -o /dev/null -w '%{url_effective}' "$1" && return 0
	fi
	curl -s -f -L --connect-timeout 15 -m 30 -o /dev/null -w '%{url_effective}' "$1"
}

# set_status <task> <text>
set_status() {
	echo "$2" > "$TEMP_DIR/$1.status"
}
