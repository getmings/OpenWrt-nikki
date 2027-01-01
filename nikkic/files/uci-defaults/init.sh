#!/bin/sh

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

# check nikkic.config.init
init=$(uci -q get nikkic.config.init); [ -z "$init" ] && return

# generate random string for api secret and authentication password
random=$(awk 'BEGIN{srand(); printf "%06d", int(rand() * 1000000)}')

# set nikkic.mixin.api_secret
uci set nikkic.mixin.api_secret="$random"

# set nikkic.@authentication[0].password
uci set nikkic.@authentication[0].password="$random"

# remove nikkic.config.init
uci del nikkic.config.init

# commit
uci commit nikkic

# exit with 0
exit 0
