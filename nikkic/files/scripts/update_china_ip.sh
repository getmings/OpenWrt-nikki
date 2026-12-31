#!/bin/sh

# refresh the China mainland IP sets and the domain list used by the bypass options

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"

PREFIX="https://ghproxy.sectl.cn/https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo"
DEFAULT_URL="$PREFIX/geoip/cn.list"
DEFAULT_DOMAIN_URL="$PREFIX/geosite/cn.mrs"

failures=""

fail() {
	log "China List" "$1"
	set_status "update_china_ip" "failed: $1"
	exit 1
}

prepare_files

exec 9> "$TEMP_DIR/update_china_ip.lock"
flock -n 9 || exit 0

set_status "update_china_ip" "running"

work="$TEMP_DIR/china_ip"
rm -rf "$work"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work" || fail "Cannot create a temporary directory."

# same filesystem rename, so a power cut never leaves half a file
save() {
	mkdir -p "${2%/*}" && cp "$1" "$2.new" && mv -f "$2.new" "$2"
}

# generate <list> <set> <type> <output>
generate() {
	{
		printf '#!/usr/sbin/nft -f\n\ntable inet nikkic {\n\tset %s {\n\t\ttype %s\n\t\tflags interval\n\t\tauto-merge\n\t\telements = {\n' "$2" "$3"
		sed 's/^/\t\t\t/; s/$/,/' "$1"
		printf '\t\t}\n\t}\n}\n'
	} > "$4"
}

# returns an error message instead of leaving, so the domain list is still tried
update_ip() {
	local url file
	url=$(uci -q get nikkic.proxy.china_ip_url)
	[ -n "$url" ] || url="$DEFAULT_URL"
	log "China List" "Download: $url"
	download "$url" "$work/cn.list" 2000000 || { echo "IP list download failed."; return 1; }

	# one CIDR per line, IPv4 and IPv6 mixed
	tr -d '\r' < "$work/cn.list" | grep -v -e '^#' -e '^$' > "$work/all"
	grep -q -v -E '^([0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}|[0-9a-fA-F]*:[0-9a-fA-F:]*/[0-9]{1,3})$' "$work/all" && { echo "Invalid IP list."; return 1; }
	grep -v ':' "$work/all" > "$work/v4"
	grep ':' "$work/all" > "$work/v6"

	# a truncated or unrelated file must not replace the lists
	[ "$(wc -l < "$work/v4")" -ge 1000 ] && [ "$(wc -l < "$work/v4")" -le 50000 ] || { echo "Unexpected IPv4 entry count."; return 1; }
	[ "$(wc -l < "$work/v6")" -ge 100 ] && [ "$(wc -l < "$work/v6")" -le 50000 ] || { echo "Unexpected IPv6 entry count."; return 1; }

	generate "$work/v4" china_ip ipv4_addr "$work/geoip_cn.nft"
	generate "$work/v6" china_ip6 ipv6_addr "$work/geoip6_cn.nft"

	if cmp -s "$work/geoip_cn.nft" "$GEOIP_CN_NFT" && cmp -s "$work/geoip6_cn.nft" "$GEOIP6_CN_NFT"; then
		log "China List" "IP list unchanged."
		return 0
	fi

	# let nft validate both files without applying anything
	for file in geoip_cn.nft geoip6_cn.nft; do
		sed 's/^table inet nikkic {/table inet nikkic_check {/' "$work/$file" | nft -c -f - || { echo "nft rejected the new IP list."; return 1; }
	done

	# both live sets are swapped in a single transaction
	: > "$work/apply.nft"
	if [ "$(uci -q get nikkic.proxy.bypass_china_mainland_ip)" = 1 ] && nft list set inet nikkic china_ip > /dev/null 2>&1; then
		{ echo "flush set inet nikkic china_ip"; cat "$work/geoip_cn.nft"; } >> "$work/apply.nft"
	fi
	if [ "$(uci -q get nikkic.proxy.bypass_china_mainland_ip6)" = 1 ] && nft list set inet nikkic china_ip6 > /dev/null 2>&1; then
		{ echo "flush set inet nikkic china_ip6"; cat "$work/geoip6_cn.nft"; } >> "$work/apply.nft"
	fi
	if [ -s "$work/apply.nft" ]; then
		nft -f "$work/apply.nft" || { echo "Cannot refresh the live IP sets."; return 1; }
	fi

	save "$work/geoip_cn.nft" "$GEOIP_CN_NFT" && save "$work/geoip6_cn.nft" "$GEOIP6_CN_NFT" || { echo "Cannot save the IP list."; return 1; }
	log "China List" "IP list updated: IPv4 $(wc -l < "$work/v4"), IPv6 $(wc -l < "$work/v6")."
}

# ask a running core to reload the provider, best effort
refresh_provider() {
	local listen secret
	pidof concord > /dev/null 2>&1 || return 0
	listen=$(yq -M '.external-controller // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	secret=$(yq -M '.secret // ""' "$RUN_PROFILE_PATH" 2>/dev/null)
	[ -n "$listen" ] || return 0
	curl -s -f -m 60 --noproxy '*' -X PUT ${secret:+--oauth2-bearer "$secret"} "http://127.0.0.1:${listen##*:}/providers/rules/nikkic-cn-domain" > /dev/null 2>&1
}

update_domain() {
	local url size
	url=$(uci -q get nikkic.proxy.china_domain_url)
	[ -n "$url" ] || url="$DEFAULT_DOMAIN_URL"
	log "China List" "Download: $url"
	download "$url" "$work/cn.mrs" 5000000 || { echo "Domain list download failed."; return 1; }
	# mrs files are zstd streams
	size=$(wc -c < "$work/cn.mrs")
	[ "$size" -ge 100000 ] && [ "$(head -c 4 "$work/cn.mrs")" = "$(printf '\050\265\057\375')" ] || { echo "Invalid domain list."; return 1; }
	if cmp -s "$work/cn.mrs" "$CN_DOMAIN_PATH"; then
		log "China List" "Domain list unchanged."
		return 0
	fi
	save "$work/cn.mrs" "$CN_DOMAIN_PATH" || { echo "Cannot save the domain list."; return 1; }
	refresh_provider
	log "China List" "Domain list updated."
}

for task in update_ip update_domain; do
	message=$($task) || failures="$failures $message"
done

[ -z "$failures" ] || fail "${failures# } The current files are kept for what failed."

set_status "update_china_ip" "success"
