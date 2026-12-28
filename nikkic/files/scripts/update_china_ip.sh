#!/bin/sh

# refresh the nftables sets used by "Bypass China Mainland IP"

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"

DEFAULT_URL="https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.list"

fail() {
	log "China IP" "$1"
	set_status "update_china_ip" "failed: $1"
	exit 1
}

prepare_files

exec 9> "$TEMP_DIR/update_china_ip.lock"
flock -n 9 || exit 0

set_status "update_china_ip" "running"

url=$(uci -q get nikkic.proxy.china_ip_url)
[ -n "$url" ] || url="$DEFAULT_URL"

work="$TEMP_DIR/china_ip"
rm -rf "$work"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"

log "China IP" "Download: $url"
download "$url" "$work/cn.list" text || fail "Download failed, the current lists are kept."

# one CIDR per line, IPv4 and IPv6 mixed
tr -d '\r' < "$work/cn.list" | grep -v -e '^#' -e '^$' > "$work/all"
grep -q -v -E '^([0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}|[0-9a-fA-F]*:[0-9a-fA-F:]*/[0-9]{1,3})$' "$work/all" && fail "Invalid list, the current lists are kept."
grep -v ':' "$work/all" > "$work/v4"
grep ':' "$work/all" > "$work/v6"

# a truncated or unrelated file must not replace the lists
[ "$(wc -l < "$work/v4")" -ge 1000 ] || fail "Too few IPv4 entries, the current lists are kept."
[ "$(wc -l < "$work/v6")" -ge 100 ] || fail "Too few IPv6 entries, the current lists are kept."

# generate <list> <set> <type> <output>
generate() {
	{
		printf '#!/usr/sbin/nft -f\n\ntable inet nikkic {\n\tset %s {\n\t\ttype %s\n\t\tflags interval\n\t\tauto-merge\n\t\telements = {\n' "$2" "$3"
		sed 's/^/\t\t\t/; s/$/,/' "$1"
		printf '\t\t}\n\t}\n}\n'
	} > "$4"
}
generate "$work/v4" china_ip ipv4_addr "$work/geoip_cn.nft"
generate "$work/v6" china_ip6 ipv6_addr "$work/geoip6_cn.nft"

# let nft validate both files without applying anything
for file in geoip_cn.nft geoip6_cn.nft; do
	sed 's/^table inet nikkic {/table inet nikkic_check {/' "$work/$file" | nft -c -f - || fail "nft rejected the new list, the current lists are kept."
done

# refresh the live sets in one transaction each
refresh() {
	local option set file
	option="$1"
	set="$2"
	file="$3"
	[ "$(uci -q get "nikkic.proxy.$option")" = 1 ] || return 0
	nft list set inet nikkic "$set" > /dev/null 2>&1 || return 0
	{ echo "flush set inet nikkic $set"; cat "$file"; } | nft -f -
}
refresh bypass_china_mainland_ip china_ip "$work/geoip_cn.nft" || fail "Cannot refresh the live IPv4 set."
refresh bypass_china_mainland_ip6 china_ip6 "$work/geoip6_cn.nft" || fail "Cannot refresh the live IPv6 set."

# same filesystem rename, so a power cut never leaves half a file
for file in geoip_cn.nft geoip6_cn.nft; do
	cp "$work/$file" "$NFT_DIR/$file.new" && mv -f "$NFT_DIR/$file.new" "$NFT_DIR/$file" || fail "Cannot save $file."
done

v4=$(wc -l < "$work/v4")
v6=$(wc -l < "$work/v6")
log "China IP" "Update successful: IPv4 $v4, IPv6 $v6."
set_status "update_china_ip" "success"
