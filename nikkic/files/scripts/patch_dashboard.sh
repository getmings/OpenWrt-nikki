#!/bin/sh

# Apply Concord compatibility patches to an extracted Zashboard directory
# and refresh the service worker revision hash so updated JS is served immediately.

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

PATCH_FILE="${NIKKIC_DASHBOARD_PATCHES:-/usr/share/nikkic/dashboard-patches.json}"
DASH_DIR="$1"

[ -n "$DASH_DIR" ] && [ -d "$DASH_DIR" ] || exit 1
[ -f "$PATCH_FILE" ] || exit 0
[ -d "$DASH_DIR/assets" ] || exit 0

applied=0
for bundle in "$DASH_DIR"/assets/index-*.js; do
	[ -f "$bundle" ] || continue
	res=$(ucode -e '
		import { readfile, writefile } from "fs";
		const patch_path = ARGV[0];
		const bundle_path = ARGV[1];
		const patches = json(readfile(patch_path) ?? "[]");
		if (type(patches) != "array") exit(0);
		let text = readfile(bundle_path);
		if (type(text) != "string") exit(0);
		let count = 0;
		for (let item in patches) {
			if (type(item) != "array" || length(item) != 2) continue;
			const old_s = item[0];
			const new_s = item[1];
			if (index(text, new_s) >= 0) continue;
			const pos = index(text, old_s);
			if (pos >= 0) {
				text = substr(text, 0, pos) + new_s + substr(text, pos + length(old_s));
				count++;
			}
		}
		if (count > 0) {
			writefile(bundle_path, text);
		}
		printf("%d", count);
	' "$PATCH_FILE" "$bundle" 2>/dev/null)
	case "$res" in ''|*[!0-9]*) res=0 ;; esac
	if [ "$res" -gt 0 ]; then
		applied=$((applied + res))
		if [ -f "$DASH_DIR/sw.js" ]; then
			bname=$(basename "$bundle")
			rev=$(sha256sum "$bundle" | awk '{print $1}')
			ucode -e '
				import { readfile, writefile } from "fs";
				const sw_path = ARGV[0];
				const bname = ARGV[1];
				const rev = ARGV[2];
				let sw = readfile(sw_path);
				if (type(sw) != "string") exit(0);
				const old_a = `url:"assets/${bname}",revision:null`;
				const new_a = `url:"assets/${bname}",revision:"${rev}"`;
				const old_re = regexp(`url:"assets/${replace(bname, ".", "\\.")}",revision:"[^"]*"`);
				if (index(sw, old_a) >= 0) {
					sw = replace(sw, old_a, new_a);
					writefile(sw_path, sw);
				} else if (match(sw, old_re)) {
					sw = replace(sw, old_re, new_a);
					writefile(sw_path, sw);
				}
			' "$DASH_DIR/sw.js" "$bname" "$rev" 2>/dev/null || :
		fi
	fi
done

if [ "$applied" -gt 0 ]; then
	log "Dashboard" "Applied $applied Concord compatibility patches."
else
	log "Dashboard" "No matching Zashboard v3.30.0 patch anchors (already patched or different UI version)."
fi
exit 0
