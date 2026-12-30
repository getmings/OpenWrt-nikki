#!/bin/sh

# Refresh the nftables sets used by "Bypass China Mainland IP" / IP6
# and the geosite_cn.mrs rule-set used by Fake-IP CN domain bypass.

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"

DEFAULT_CHINA_IP_URL="https://ghproxy.sectl.cn/https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geoip/cn.list"
DEFAULT_GEOSITE_CN_URL="https://ghproxy.sectl.cn/https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/cn.mrs"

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
[ -n "$url" ] || url="$DEFAULT_CHINA_IP_URL"

geosite_url=$(uci -q get nikkic.proxy.geosite_cn_url)
[ -n "$geosite_url" ] || geosite_url="$DEFAULT_GEOSITE_CN_URL"

work=$(mktemp -d "${TMPDIR:-/tmp}/nikkic-china-ip.XXXXXX") || fail "Cannot create temporary directory."
trap 'rm -rf "$work"' EXIT

log "China IP" "Download CNIP list: $url"
download "$url" "$work/cn.list" || fail "CNIP download failed, the current lists are kept."
[ "$(wc -c < "$work/cn.list")" -le 2000000 ] || fail "Unexpected CNIP list size, the current lists are kept."

# One CIDR per line, IPv4 and IPv6 mixed
awk -v v4="$work/v4" -v v6="$work/v6" '
	/^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
	{
		sub(/\r$/, "")
		if ($0 !~ /^[0-9a-fA-F:.]+\/[0-9]+$/) exit 1
		if (index($0, ":")) print > v6
		else print > v4
	}
' "$work/cn.list" || fail "Invalid CNIP list, the current lists are kept."

[ -f "$work/v4" ] || fail "Missing IPv4 addresses, the current lists are kept."
[ -f "$work/v6" ] || fail "Missing IPv6 addresses, the current lists are kept."

v4=$(wc -l < "$work/v4")
v6=$(wc -l < "$work/v6")
# Guard against truncated or unrelated files
[ "$v4" -ge 500 ] && [ "$v4" -le 50000 ] || fail "Unexpected IPv4 entry count ($v4), the current lists are kept."
[ "$v6" -ge 50 ] && [ "$v6" -le 50000 ] || fail "Unexpected IPv6 entry count ($v6), the current lists are kept."

# generate <list> <set> <type> <output>
generate() {
	{
		printf 'table inet nikkic {\n\tset %s {\n\t\ttype %s\n\t\tflags interval\n\t\tauto-merge\n\t\telements = {\n' "$2" "$3"
		sed 's/^/\t\t\t/; s/$/,/' "$1"
		printf '\t\t}\n\t}\n}\n'
	} > "$4"
}
generate "$work/v4" china_ip ipv4_addr "$work/geoip_cn.nft"
generate "$work/v6" china_ip6 ipv6_addr "$work/geoip6_cn.nft"

# Validate both families before touching live firewall sets
{
	sed '1s/table inet nikkic {/table inet nikkic_cn_check {/' "$work/geoip_cn.nft"
	sed '1s/table inet nikkic {/table inet nikkic_cn_check {/' "$work/geoip6_cn.nft"
	printf '%s\n' 'delete table inet nikkic_cn_check'
} > "$work/check.nft"
nft -c -f "$work/check.nft" || fail "nft rejected the new list, the current lists are kept."

# Build atomic live apply and rollback batches
live4=0
live6=0
if [ -f "$STARTED_FLAG_PATH" ] && nft list tables 2>/dev/null | grep -Fxq 'table inet nikkic'; then
	[ "$(uci -q get nikkic.proxy.bypass_china_mainland_ip)" = 1 ] && nft list set inet nikkic china_ip > /dev/null 2>&1 && live4=1
	[ "$(uci -q get nikkic.proxy.bypass_china_mainland_ip6)" = 1 ] && nft list set inet nikkic china_ip6 > /dev/null 2>&1 && live6=1
fi

build_batch() {
	if [ "$live4" = 1 ]; then
		printf '%s\n' 'flush set inet nikkic china_ip'
		cat "$1/geoip_cn.nft"
	fi
	if [ "$live6" = 1 ]; then
		printf '%s\n' 'flush set inet nikkic china_ip6'
		cat "$1/geoip6_cn.nft"
	fi
}

ip_changed=1
if cmp -s "$GEOIP_CN_NFT" "$work/geoip_cn.nft" && cmp -s "$GEOIP6_CN_NFT" "$work/geoip6_cn.nft"; then
	ip_changed=0
fi

if [ "$ip_changed" = 1 ]; then
	build_batch "$work" > "$work/apply.nft"
	if [ -s "$work/apply.nft" ]; then
		build_batch "$NFT_DIR" > "$work/rollback.nft"
		nft -f "$work/apply.nft" || fail "Firewall update failed, the current lists are kept."
	fi
	# Save atomically on the same filesystem
	for file in geoip_cn.nft geoip6_cn.nft; do
		if ! (cp "$work/$file" "$NFT_DIR/$file.new" && mv -f "$NFT_DIR/$file.new" "$NFT_DIR/$file"); then
			rm -f "$NFT_DIR/$file.new"
			if [ -s "$work/rollback.nft" ]; then
				nft -f "$work/rollback.nft" || :
			fi
			fail "Cannot save $file."
		fi
	done
	log "China IP" "CNIP updated: IPv4 $v4, IPv6 $v6."
else
	log "China IP" "CNIP unchanged: IPv4 $v4, IPv6 $v6."
fi

# Download and atomically update geosite_cn.mrs
mrs_status="unchanged"
log "China IP" "Download geosite_cn.mrs: $geosite_url"
if download "$geosite_url" "$work/geosite_cn.mrs"; then
	mrs_size=$(wc -c < "$work/geosite_cn.mrs")
	if [ "$mrs_size" -ge 1024 ] && [ "$mrs_size" -le 10485760 ]; then
		if ! cmp -s "$GEOSITE_CN_MRS" "$work/geosite_cn.mrs"; then
			cp "$work/geosite_cn.mrs" "$GEOSITE_CN_MRS.new" && mv -f "$GEOSITE_CN_MRS.new" "$GEOSITE_CN_MRS" || fail "Cannot save geosite_cn.mrs."
			if [ -d "$RULE_PROVIDERS_DIR" ]; then
				cp "$GEOSITE_CN_MRS" "$RULE_PROVIDERS_DIR/nikkic-cn-domain.mrs.new" && mv -f "$RULE_PROVIDERS_DIR/nikkic-cn-domain.mrs.new" "$RULE_PROVIDERS_DIR/nikkic-cn-domain.mrs" || :
			fi
			mrs_status="updated (${mrs_size} B)"
			log "China IP" "geosite_cn.mrs updated (${mrs_size} B)."
		else
			log "China IP" "geosite_cn.mrs unchanged."
		fi
	else
		fail "Unexpected geosite_cn.mrs size ($mrs_size B), the current file is kept."
	fi
else
	fail "geosite_cn.mrs download failed, the current file is kept."
fi

log "China IP" "Update successful: IPv4 $v4, IPv6 $v6, geosite_cn.mrs $mrs_status."
set_status "update_china_ip" "success"
