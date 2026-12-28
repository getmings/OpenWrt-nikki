#!/bin/sh

# concord needs an mmdb for GEOIP rules, fetch it before the core starts
# without "force" nothing happens when one is already there

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"

DEFAULT_URL="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb"

prepare_files

if [ "$1" != "force" ]; then
	for name in Country.mmdb geoip.db geoip.metadb GEOIP.metadb; do
		[ -s "$RUN_DIR/$name" ] && exit 0
	done
fi

exec 9> "$TEMP_DIR/update_mmdb.lock"
flock -n 9 || exit 0

url=$(uci -q get nikkic.mixin.geoip_mmdb_url)
tmp="$RUN_DIR/Country.mmdb.tmp"
trap 'rm -f "$tmp" "$tmp.rank"' EXIT

log "MMDB" "Download."
# the configured url first, the default one if that fails
for source in $url $([ "$url" = "$DEFAULT_URL" ] || echo "$DEFAULT_URL"); do
	if download "$source" "$tmp" mmdb; then
		mv -f "$tmp" "$RUN_DIR/Country.mmdb"
		log "MMDB" "Update successful."
		exit 0
	fi
done
log "MMDB" "Download failed."
exit 1
