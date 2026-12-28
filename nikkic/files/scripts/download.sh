#!/bin/sh

# shared by the update scripts, source after include.sh

# used when "nikkic.mirror.url" is empty (upgraded installs keep their old config file)
DEFAULT_MIRRORS="https://fastly.jsdelivr.net/ https://testingcf.jsdelivr.net/ https://cdn.jsdelivr.net/ https://gh-proxy.com/ https://ghfast.top/ https://gh.acmsz.top/ https://git.yylx.win/"

# check_file <file> <mmdb|archive|text>: reject error pages and truncated files
check_file() {
	[ -s "$1" ] || return 1
	case "$2" in
		mmdb) [ "$(wc -c < "$1")" -ge 10000 ] && grep -q "MaxMind.com" "$1" ;;
		archive) unzip -tq "$1" > /dev/null 2>&1 || tar -tzf "$1" > /dev/null 2>&1 ;;
		text) [ "$(head -c 1 "$1")" != "<" ] ;;
	esac
}

# candidates <url>: the url itself and its mirrored forms, one per line
candidates() {
	local url mirrors mirror
	url="$1"
	echo "$url"
	case "$url" in
		https://github.com/*|https://raw.githubusercontent.com/*) ;;
		*) return ;;
	esac
	mirrors=$(uci -q get nikkic.mirror.url)
	for mirror in ${mirrors:-$DEFAULT_MIRRORS}; do
		mirror="${mirror%/}"
		case "$mirror" in
			*jsdelivr*)
				# jsdelivr cannot serve release assets, only meta-rules-dat also has its files in a branch
				case "$url" in
					https://github.com/MetaCubeX/meta-rules-dat/releases/*/*)
						echo "$mirror/gh/MetaCubeX/meta-rules-dat@release/${url##*/}" ;;
				esac
				;;
			*) echo "$mirror/$url" ;;
		esac
	done
}

# rank <url>: test all candidates in parallel, print "<seconds> <url>" of the reachable ones, fastest first
rank() {
	local dir candidate i
	dir="$TEMP_DIR/probe.$$"
	i=0
	mkdir -p "$dir"
	for candidate in $(candidates "$1"); do
		i=$((i + 1))
		(
			t=$(curl -s -f -L -r 0-1023 --connect-timeout 5 -m 8 -o /dev/null -w '%{time_total}' "$candidate") &&
				echo "$t $candidate" > "$dir/$i"
		) &
	done
	wait
	cat "$dir"/* 2>/dev/null | sort -n
	rm -rf "$dir"
}

# fetch <url> <output file> <type> [curl options]
fetch() {
	local url output type
	url="$1"
	output="$2"
	type="$3"
	shift 3
	rm -f "$output"
	# give up on a stalled source, so the next one gets its turn
	curl -s -f -L --connect-timeout 10 -m 180 --speed-limit 1024 --speed-time 20 "$@" -o "$output" "$url" &&
		check_file "$output" "$type"
}

# download <url> <output file> <type>
# running core first, then the mirrors from fastest to slowest, then directly
download() {
	local url output type port auth seconds candidate
	url="$1"
	output="$2"
	type="$3"
	if [ -f "$RUN_PROFILE_PATH" ]; then
		port=$(yq -M '.mixed-port // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
		auth=$(yq -M '.authentication[0] // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	fi
	if [ -n "$port" ] && [ "$port" != "0" ]; then
		fetch "$url" "$output" "$type" -x "http://127.0.0.1:$port" ${auth:+--proxy-user "$auth"} && return 0
	fi
	rank "$url" > "$output.rank"
	while read -r seconds candidate; do
		log "Download" "Try (${seconds}s): $candidate"
		if fetch "$candidate" "$output" "$type" < /dev/null; then
			rm -f "$output.rank"
			return 0
		fi
		log "Download" "Failed: $candidate"
	done < "$output.rank"
	rm -f "$output.rank"
	log "Download" "Try directly: $url"
	fetch "$url" "$output" "$type" && return 0
	rm -f "$output"
	return 1
}

# set_status <task> <text>
set_status() {
	echo "$2" > "$TEMP_DIR/$1.status"
}
