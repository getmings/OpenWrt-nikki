#!/bin/sh

# shared by the update scripts, source after include.sh

# download <url> <output file>
# goes through the running core first (github is often unreachable directly), then directly
download() {
	local url output port auth
	url="$1"
	output="$2"
	if [ -f "$RUN_PROFILE_PATH" ]; then
		port=$(yq -M '.mixed-port // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
		auth=$(yq -M '.authentication[0] // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	fi
	if [ -n "$port" ] && [ "$port" != "0" ]; then
		if curl -s -f -L --connect-timeout 10 -m 180 -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} -o "$output" "$url"; then
			return 0
		fi
	fi
	curl -s -f -L --connect-timeout 15 -m 180 --retry 1 -o "$output" "$url"
}

# set_status <task> <text>
set_status() {
	echo "$2" > "$TEMP_DIR/$1.status"
}
