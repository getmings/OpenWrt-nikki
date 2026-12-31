#!/bin/sh

# concord has no /upgrade/ui and ignores external-ui-url, so the dashboard is installed here.
# Zashboard is adapted to concord on every install, see adapt_dashboard.uc.
# concord reads the external-ui directory on every request, no restart is needed.

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"
. "$SH_DIR/download.sh"
. "$SH_DIR/space.sh"

DEFAULT_UI_URL="https://ghproxy.sectl.cn/https://github.com/Zephyruso/zashboard/releases/latest/download/dist-cdn-fonts.zip"

fail() {
	log "Dashboard" "$1"
	set_status "update_dashboard" "failed: $1"
	exit 1
}

prepare_files

# one update at a time
exec 9> "$TEMP_DIR/update_dashboard.lock"
flock -n 9 || exit 0

[ -f "$RUN_PROFILE_PATH" ] || fail "Start the service once before updating the dashboard."

ui_path=$(yq -M '.external-ui // ""' "$RUN_PROFILE_PATH")
ui_name=$(yq -M '.external-ui-name // ""' "$RUN_PROFILE_PATH")
ui_url=$(yq -M '.external-ui-url // ""' "$RUN_PROFILE_PATH")
[ -n "$ui_url" ] || ui_url=$(uci -q get nikkic.mixin.ui_url)
[ -n "$ui_url" ] || ui_url="$DEFAULT_UI_URL"

# called at start: only install when a dashboard is configured but absent
if [ "$1" = "if-missing" ]; then
	[ -n "$ui_path" ] || exit 0
fi

[ -n "$ui_path" ] || fail "external-ui is not configured."

# the target gets replaced as a whole, so it must be a directory strictly inside the run directory
case "$ui_path" in
	"$RUN_DIR"/*) ui_path="${ui_path#"$RUN_DIR"/}" ;;
	/*) fail "external-ui must be inside $RUN_DIR: $ui_path" ;;
esac
ui_path="${ui_path#./}"
ui_path="${ui_path%/}"
case "/$ui_path/" in
	//|*//*|*/./*|*/../*) fail "Unsafe external-ui path: $ui_path" ;;
esac
case "$ui_path" in
	providers|providers/*) fail "Unsafe external-ui path: $ui_path" ;;
esac
case "$ui_name" in
	.|..|*/*) fail "Unsafe external-ui-name: $ui_name" ;;
esac
target="$RUN_DIR/$ui_path${ui_name:+/$ui_name}"

# concord refuses paths through symlinks
check="$RUN_DIR"
for part in $(echo "${target#"$RUN_DIR"/}" | tr '/' ' '); do
	check="$check/$part"
	[ -L "$check" ] && fail "external-ui must not go through a symlink: $check"
done

if [ "$1" = "if-missing" ] && [ -f "$target/index.html" ]; then
	# a dashboard installed by an older version still has to be adapted, work on a copy
	if [ ! -f "$target/.concord-adapted" ] && grep -q -i zashboard "$target/index.html"; then
		copy="$RUN_DIR/.ui-adapt"
		rm -rf "$copy"
		if check_space "$RUN_DIR" "$(($(du -sk "$target" | cut -f 1) * 1024))" && cp -a "$target" "$copy" && ucode "$ADAPT_DASHBOARD_UC" "$copy" >> "$APP_LOG_PATH" 2>&1; then
			mv "$target" "$copy.old" && mv "$copy" "$target" && log "Dashboard" "Adapted to concord."
		fi
		rm -rf "$copy" "$copy.old"
	fi
	exit 0
fi

# never delete a directory that does not look like a dashboard
if [ -d "$target" ] && [ ! -f "$target/index.html" ] && [ -n "$(ls -A "$target")" ] && [ -z "$ui_name" ]; then
	# a directory holding only named dashboards is fine to replace
	for entry in "$target"/*; do
		[ -f "$entry/index.html" ] || fail "Refusing to replace a directory that is not a dashboard: $target"
	done
fi

set_status "update_dashboard" "running"
log "Dashboard" "Download: $ui_url"

archive="$TEMP_DIR/dashboard.archive"
work="$RUN_DIR/.ui-update"
rm -rf "$work" "$archive"
trap 'rm -rf "$work" "$archive"' EXIT
mkdir -p "$work/new" || fail "Cannot create a temporary directory."

download "$ui_url" "$archive" || fail "Download failed."

size=$(unzip -l "$archive" 2>/dev/null | awk 'END { print $1 }')
case "$size" in
	''|*[!0-9]*) ;;
	*) check_space "$RUN_DIR" "$size" || fail "$SPACE_ERROR" ;;
esac

if ! unzip -q "$archive" -d "$work/new" > /dev/null 2>&1; then
	tar -xzf "$archive" -C "$work/new" > /dev/null 2>&1 || fail "Cannot extract the archive, check free space."
fi

# github archives wrap everything in one directory
root="$work/new"
if [ ! -f "$root/index.html" ]; then
	for entry in "$work/new"/*; do
		[ -f "$entry/index.html" ] && root="$entry" && break
	done
fi
[ -f "$root/index.html" ] || fail "The archive has no index.html."

if ! ucode "$ADAPT_DASHBOARD_UC" "$root" >> "$APP_LOG_PATH" 2>&1; then
	# keep the adapted dashboard in place; with none installed yet, an unadapted one beats nothing
	[ -f "$target/index.html" ] && fail "The new dashboard cannot be adapted to concord, the current one is kept."
	log "Dashboard" "Installed without the concord adaptations."
fi

mkdir -p "$(dirname "$target")" || fail "Cannot create the parent directory."
if [ -e "$target" ]; then
	mv "$target" "$work/old" || fail "Cannot move the old dashboard."
fi
if ! mv "$root" "$target"; then
	[ -e "$work/old" ] && mv "$work/old" "$target"
	fail "Cannot install the new dashboard."
fi

log "Dashboard" "Update successful."
set_status "update_dashboard" "success"
