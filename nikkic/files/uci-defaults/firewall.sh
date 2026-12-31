#!/bin/sh

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

uci -q batch <<-EOF > /dev/null
	del firewall.nikkic
	set firewall.nikkic=include
	set firewall.nikkic.type=script
	set firewall.nikkic.path=$FIREWALL_INCLUDE_SH
	set firewall.nikkic.fw4_compatible=1
	commit firewall
EOF
