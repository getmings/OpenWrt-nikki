#!/bin/sh

. "$IPKG_INSTROOT/etc/nikkic/scripts/include.sh"

# since v1.18.0

mixin_rule=$(uci -q get nikkic.mixin.rule); [ -z "$mixin_rule" ] && uci set nikkic.mixin.rule=0

mixin_rule_provider=$(uci -q get nikkic.mixin.rule_provider); [ -z "$mixin_rule_provider" ] && uci set nikkic.mixin.rule_provider=0

# since v1.19.0

uci show nikkic | grep -E 'nikkic\.@rule\[[[:digit:]]+\].match=' | sed 's/nikkic.@rule\[\([[:digit:]]\+\)\].match=.*/rename nikkic.@rule[\1].match=matcher/' | uci batch

# since v1.19.1

proxy_fake_ip_ping_hijack=$(uci -q get nikkic.proxy.fake_ip_ping_hijack); [ -z "$proxy_fake_ip_ping_hijack" ] && uci set nikkic.proxy.fake_ip_ping_hijack=0

# since v1.20.0

mixin_api_port=$(uci -q get nikkic.mixin.api_port); [ -n "$mixin_api_port" ] && {
	uci del nikkic.mixin.api_port
	uci set nikkic.mixin.api_listen="[::]:$mixin_api_port"
}

mixin_dns_port=$(uci -q get nikkic.mixin.dns_port); [ -n "$mixin_dns_port" ] && {
	uci del nikkic.mixin.dns_port
	uci set nikkic.mixin.dns_listen="[::]:$mixin_dns_port"
}

# since v1.22.0

proxy_transparent_proxy=$(uci -q get nikkic.proxy.transparent_proxy); [ -n "$proxy_transparent_proxy" ] && {
	uci rename nikkic.proxy.transparent_proxy=enabled
	uci rename nikkic.proxy.tcp_transparent_proxy_mode=tcp_mode
	uci rename nikkic.proxy.udp_transparent_proxy_mode=udp_mode

	uci add nikkic router_access_control
	uci set nikkic.@router_access_control[-1].enabled=1
	proxy_bypass_user=$(uci -q get nikkic.proxy.bypass_user); [ -n "$proxy_bypass_user" ] && {
		for router_access_control_user in $proxy_bypass_user; do
			uci add_list nikkic.@router_access_control[-1].user="$router_access_control_user"
		done
	}
	proxy_bypass_group=$(uci -q get nikkic.proxy.bypass_group); [ -n "$proxy_bypass_group" ] && {
		for router_access_control_group in $proxy_bypass_group; do
			uci add_list nikkic.@router_access_control[-1].group="$router_access_control_group"
		done
	}
	proxy_bypass_cgroup=$(uci -q get nikkic.proxy.bypass_cgroup); [ -n "$proxy_bypass_cgroup" ] && {
		for router_access_control_cgroup in $proxy_bypass_cgroup; do
			uci add_list nikkic.@router_access_control[-1].cgroup="$router_access_control_cgroup"
		done
	}
	uci set nikkic.@router_access_control[-1].proxy=0

	uci add nikkic router_access_control
	uci set nikkic.@router_access_control[-1].enabled=1
	uci set nikkic.@router_access_control[-1].proxy=1

	uci add_list nikkic.proxy.lan_inbound_interface=lan

	proxy_access_control_mode=$(uci -q get nikkic.proxy.access_control_mode)

	[ "$proxy_access_control_mode" != "all" ] && {
		proxy_acl_ip=$(uci -q get nikkic.proxy.acl_ip); [ -n "$proxy_acl_ip" ] && {
			for ip in $proxy_acl_ip; do
				uci add nikkic lan_access_control
				uci set nikkic.@lan_access_control[-1].enabled=1
				uci add_list nikkic.@lan_access_control[-1].ip="$ip"
				[ "$proxy_access_control_mode" = "allow" ] && uci set nikkic.@lan_access_control[-1].proxy=1
				[ "$proxy_access_control_mode" = "block" ] && uci set nikkic.@lan_access_control[-1].proxy=0
			done
		}
		proxy_acl_ip6=$(uci -q get nikkic.proxy.acl_ip6); [ -n "$proxy_acl_ip6" ] && {
			for ip6 in $proxy_acl_ip6; do
				uci add nikkic lan_access_control
				uci set nikkic.@lan_access_control[-1].enabled=1
				uci add_list nikkic.@lan_access_control[-1].ip6="$ip6"
				[ "$proxy_access_control_mode" = "allow" ] && uci set nikkic.@lan_access_control[-1].proxy=1
				[ "$proxy_access_control_mode" = "block" ] && uci set nikkic.@lan_access_control[-1].proxy=0
			done
		}
		proxy_acl_mac=$(uci -q get nikkic.proxy.acl_mac); [ -n "$proxy_acl_mac" ] && {
			for mac in $proxy_acl_mac; do
				uci add nikkic lan_access_control
				uci set nikkic.@lan_access_control[-1].enabled=1
				uci add_list nikkic.@lan_access_control[-1].mac="$mac"
				[ "$proxy_access_control_mode" = "allow" ] && uci set nikkic.@lan_access_control[-1].proxy=1
				[ "$proxy_access_control_mode" = "block" ] && uci set nikkic.@lan_access_control[-1].proxy=0
			done
		}
	}

	[ "$proxy_access_control_mode" != "allow" ] && {
		uci add nikkic lan_access_control
		uci set nikkic.@lan_access_control[-1].enabled=1
		uci set nikkic.@lan_access_control[-1].proxy=1
	}

	uci del nikkic.proxy.access_control_mode
	uci del nikkic.proxy.acl_ip
	uci del nikkic.proxy.acl_ip6
	uci del nikkic.proxy.acl_mac
	uci del nikkic.proxy.acl_interface
	uci del nikkic.proxy.bypass_user
	uci del nikkic.proxy.bypass_group
	uci del nikkic.proxy.bypass_cgroup
}

# since v1.23.0

section_routing=$(uci -q get nikkic.routing); [ -z "$section_routing" ] && {
	uci set nikkic.routing=routing
	uci set nikkic.routing.tproxy_fw_mark=0x80
	uci set nikkic.routing.tun_fw_mark=0x81
	uci set nikkic.routing.tproxy_rule_pref=1024
	uci set nikkic.routing.tun_rule_pref=1025
	uci set nikkic.routing.tproxy_route_table=80
	uci set nikkic.routing.tun_route_table=81
	uci set nikkic.routing.cgroup_id=0x12061206
	uci set nikkic.routing.cgroup_name=nikkic
}

proxy_tun_timeout=$(uci -q get nikkic.proxy.tun_timeout); [ -z "$proxy_tun_timeout" ] && uci set nikkic.proxy.tun_timeout=30

proxy_tun_interval=$(uci -q get nikkic.proxy.tun_interval); [ -z "$proxy_tun_interval" ] && uci set nikkic.proxy.tun_interval=1

# since v1.23.1

uci show nikkic | grep -o -E 'nikkic\.@router_access_control\[[[:digit:]]+\]=router_access_control' | cut -d '=' -f 1 | while read -r router_access_control; do
	for router_access_control_cgroup in $(uci -q get "$router_access_control.cgroup"); do
		[ -d "/sys/fs/cgroup/$router_access_control_cgroup" ] && continue
		[ -d "/sys/fs/cgroup/services/$router_access_control_cgroup" ] && {
			uci del_list "$router_access_control.cgroup=$router_access_control_cgroup"
			uci add_list "$router_access_control.cgroup=services/$router_access_control_cgroup"
		}
	done
done

# since v1.23.3

uci show nikkic | grep -o -E 'nikkic\.@router_access_control\[[[:digit:]]+\]=router_access_control' | cut -d '=' -f 1 | while read -r router_access_control; do
	router_access_control_proxy=$(uci -q get "$router_access_control.proxy")
	router_access_control_dns=$(uci -q get "$router_access_control.dns")
	[ -z "$router_access_control_dns" ] && uci set "$router_access_control.dns=$router_access_control_proxy"
done

uci show nikkic | grep -o -E 'nikkic\.@lan_access_control\[[[:digit:]]+\]=lan_access_control' | cut -d '=' -f 1 | while read -r lan_access_control; do
	lan_access_control_proxy=$(uci -q get "$lan_access_control.proxy")
	lan_access_control_dns=$(uci -q get "$lan_access_control.dns")
	[ -z "$lan_access_control_dns" ] && uci set "$lan_access_control.dns=$lan_access_control_proxy"
done

# since v1.24.0

proxy_reserved_ip=$(uci -q get nikkic.proxy.reserved_ip); [ -z "$proxy_reserved_ip" ] && {
	uci add_list nikkic.proxy.reserved_ip=0.0.0.0/8
	uci add_list nikkic.proxy.reserved_ip=10.0.0.0/8
	uci add_list nikkic.proxy.reserved_ip=127.0.0.0/8
	uci add_list nikkic.proxy.reserved_ip=100.64.0.0/10
	uci add_list nikkic.proxy.reserved_ip=169.254.0.0/16
	uci add_list nikkic.proxy.reserved_ip=172.16.0.0/12
	uci add_list nikkic.proxy.reserved_ip=192.168.0.0/16
	uci add_list nikkic.proxy.reserved_ip=224.0.0.0/4
	uci add_list nikkic.proxy.reserved_ip=240.0.0.0/4
}

proxy_reserved_ip6=$(uci -q get nikkic.proxy.reserved_ip6); [ -z "$proxy_reserved_ip6" ] && {
	uci add_list nikkic.proxy.reserved_ip6=::/128
	uci add_list nikkic.proxy.reserved_ip6=::1/128
	uci add_list nikkic.proxy.reserved_ip6=::ffff:0:0/96
	uci add_list nikkic.proxy.reserved_ip6=100::/64
	uci add_list nikkic.proxy.reserved_ip6=64:ff9b::/96
	uci add_list nikkic.proxy.reserved_ip6=2001::/32
	uci add_list nikkic.proxy.reserved_ip6=2001:10::/28
	uci add_list nikkic.proxy.reserved_ip6=2001:20::/28
	uci add_list nikkic.proxy.reserved_ip6=2001:db8::/32
	uci add_list nikkic.proxy.reserved_ip6=2002::/16
	uci add_list nikkic.proxy.reserved_ip6=fc00::/7
	uci add_list nikkic.proxy.reserved_ip6=fe80::/10
	uci add_list nikkic.proxy.reserved_ip6=ff00::/8
}

# since v1.24.3

proxy_bypass_china_mainland_ip=$(uci -q get nikkic.proxy.bypass_china_mainland_ip)
proxy_bypass_china_mainland_ip6=$(uci -q get nikkic.proxy.bypass_china_mainland_ip6)
[ -z "$proxy_bypass_china_mainland_ip6" ] && uci set nikkic.proxy.bypass_china_mainland_ip6=$proxy_bypass_china_mainland_ip

routing_tproxy_fw_mask=$(uci -q get nikkic.routing.tproxy_fw_mask); [ -z "$routing_tproxy_fw_mask" ] && uci set nikkic.routing.tproxy_fw_mask=0xFF
routing_tun_fw_mask=$(uci -q get nikkic.routing.tun_fw_mask); [ -z "$routing_tun_fw_mask" ] && uci set nikkic.routing.tun_fw_mask=0xFF

section_procd=$(uci -q get nikkic.procd); [ -z "$section_procd" ] && {
	uci set nikkic.procd=procd
	uci set nikkic.procd.fast_reload=$(uci -q get nikkic.config.fast_reload)
	uci del nikkic.config.fast_reload
	uci del nikkic.env
}

# since v1.25.1

routing_dummy_device=$(uci -q get nikkic.routing.dummy_device); [ -z "$routing_dummy_device" ] && uci set nikkic.routing.dummy_device=nikkic-dummy

# since v1.25.2

section_core=$(uci -q get nikkic.core); [ -z "$section_core" ] && {
	uci set nikkic.core=core
	uci set nikkic.core.redirect_listener_name=redir-in
	uci set nikkic.core.tproxy_listener_name=tproxy-in
	uci set nikkic.core.tun_listener_name=tun-in
}

# since v1.25.3

config_scheduled_restart_cron=$(uci -q get nikkic.config.scheduled_restart_cron); [ -z "$config_scheduled_restart_cron" ] && uci rename nikkic.config.cron_expression="scheduled_restart_cron"

log_scheduled_clear=$(uci -q get nikkic.log.scheduled_clear); [ -z "$log_scheduled_clear" ] && uci set nikkic.log.scheduled_clear=1
log_scheduled_clear_cron=$(uci -q get nikkic.log.scheduled_clear_cron); [ -z "$log_scheduled_clear_cron" ] && uci set nikkic.log.scheduled_clear_cron="*/5 * * * *"
log_scheduled_clear_size_limit=$(uci -q get nikkic.log.scheduled_clear_size_limit); [ -z "$log_scheduled_clear_size_limit" ] && uci set nikkic.log.scheduled_clear_size_limit=1
log_scheduled_clear_size_limit_unit=$(uci -q get nikkic.log.scheduled_clear_size_limit_unit); [ -z "$log_scheduled_clear_size_limit_unit" ] && uci set nikkic.log.scheduled_clear_size_limit_unit=MB

# since v1.25.4

config_clear_at_stop=$(uci -q get nikkic.log.clear_at_stop); [ -z "$config_clear_at_stop" ] && uci set nikkic.log.clear_at_stop=1

# switch to concord

# GOMAXPROCS has an equivalent in concord
env_go_max_procs=$(uci -q get nikkic.procd.env_go_max_procs)
if [ "$env_go_max_procs" -gt 0 ] 2>/dev/null; then
	uci set nikkic.procd.env_tokio_worker_threads="$env_go_max_procs"
fi

for option in env_go_max_procs env_go_mem_limit env_safe_paths env_disable_loopback_detector env_disable_quic_go_gso env_disable_quic_go_ecn env_skip_system_ipv6_check; do
	uci -q delete "nikkic.procd.$option"
done

for option in tun_stack tun_gso tun_gso_max_size geoip_format geodata_loader geoip_dat_url; do
	uci -q delete "nikkic.mixin.$option"
done

# concord does not serve the api over tls, move it to the plain listener
mixin_api_tls_listen=$(uci -q get nikkic.mixin.api_tls_listen); [ -n "$mixin_api_tls_listen" ] && {
	mixin_api_listen=$(uci -q get nikkic.mixin.api_listen); [ -z "$mixin_api_listen" ] && uci set nikkic.mixin.api_listen="$mixin_api_tls_listen"
}
for option in api_tls_listen api_tls_cert api_tls_key api_tls_ech_key; do
	uci -q delete "nikkic.mixin.$option"
done

proxy_prefix="https://ghproxy.sectl.cn/"
rules_url="https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo"

# previous defaults move to the accelerated ones, addresses chosen by the user stay
china_ip_url=$(uci -q get nikkic.proxy.china_ip_url)
case "$china_ip_url" in
	""|"https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geoip/cn.list") uci set nikkic.proxy.china_ip_url="$proxy_prefix$rules_url/geoip/cn.list" ;;
esac
[ -z "$(uci -q get nikkic.proxy.china_domain_url)" ] && uci set nikkic.proxy.china_domain_url="$proxy_prefix$rules_url/geosite/cn.mrs"
[ -z "$(uci -q get nikkic.proxy.bypass_china_mainland_domain)" ] && uci set nikkic.proxy.bypass_china_mainland_domain=1
china_ip_update=$(uci -q get nikkic.proxy.china_ip_update); [ -z "$china_ip_update" ] && uci set nikkic.proxy.china_ip_update=0
china_ip_update_cron=$(uci -q get nikkic.proxy.china_ip_update_cron); [ -z "$china_ip_update_cron" ] && uci set nikkic.proxy.china_ip_update_cron="0 3 * * *"

ui_url=$(uci -q get nikkic.mixin.ui_url)
[ "$ui_url" = "${proxy_prefix}https://github.com/Zephyruso/zashboard/releases/latest/download/dist-pingfang-only.zip" ] &&
	uci set nikkic.mixin.ui_url="${proxy_prefix}https://github.com/Zephyruso/zashboard/releases/latest/download/dist-cdn-fonts.zip"
[ -z "$(uci -q get nikkic.mixin.geoip_mmdb_url)" ] &&
	uci set nikkic.mixin.geoip_mmdb_url="${proxy_prefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb"

[ -z "$(uci -q get nikkic.procd.core_storage)" ] && uci set nikkic.procd.core_storage=flash
[ -z "$(uci -q get nikkic.config.core_mirror)" ] && uci set nikkic.config.core_mirror="$proxy_prefix"

# commit
uci commit nikkic

# exit with 0
exit 0
