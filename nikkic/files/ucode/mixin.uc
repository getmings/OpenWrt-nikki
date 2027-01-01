#!/usr/bin/ucode

'use strict';

import { cursor } from 'uci';
import { connect } from 'ubus';
import { uci_bool, uci_int, uci_array, trim_all } from '/etc/nikkic/ucode/include.uc';

const uci = cursor();
const ubus = connect();

const config = {};

const outbound_interface = uci.get('nikkic', 'mixin', 'outbound_interface');
const outbound_interface_status = ubus.call('network.interface', 'status', { 'interface': outbound_interface });
const outbound_device = outbound_interface_status?.l3_device ?? outbound_interface_status?.device ?? '';

config['log-level'] = uci.get('nikkic', 'mixin', 'log_level');
config['mode'] = uci.get('nikkic', 'mixin', 'mode');
config['find-process-mode'] = uci.get('nikkic', 'mixin', 'match_process');
config['interface-name'] = outbound_device;
config['ipv6'] = uci_bool(uci.get('nikkic', 'mixin', 'ipv6'));
config['unified-delay'] = uci_bool(uci.get('nikkic', 'mixin', 'unify_delay'));
config['tcp-concurrent'] = uci_bool(uci.get('nikkic', 'mixin', 'tcp_concurrent'));
config['disable-keep-alive'] = uci_bool(uci.get('nikkic', 'mixin', 'disable_tcp_keep_alive'));
config['keep-alive-idle'] = uci_int(uci.get('nikkic', 'mixin', 'tcp_keep_alive_idle'));
config['keep-alive-interval'] = uci_int(uci.get('nikkic', 'mixin', 'tcp_keep_alive_interval'));

config['external-ui'] = uci.get('nikkic', 'mixin', 'ui_path');
config['external-ui-name'] = uci.get('nikkic', 'mixin', 'ui_name');
config['external-ui-url'] = uci.get('nikkic', 'mixin', 'ui_url');
config['external-controller'] = uci.get('nikkic', 'mixin', 'api_listen');
config['secret'] = uci.get('nikkic', 'mixin', 'api_secret');

// concord's own tailscale node
const tailscale = uci_bool(uci.get('nikkic', 'mixin', 'tailscale'));
if (tailscale != null) {
	config['mesh'] = { tailscale: { enable: tailscale } };
	if (tailscale) {
		const node = config['mesh']['tailscale'];
		node['hostname'] = uci.get('nikkic', 'mixin', 'tailscale_hostname');
		node['auth-key'] = uci.get('nikkic', 'mixin', 'tailscale_auth_key');
		node['control-url'] = uci.get('nikkic', 'mixin', 'tailscale_control_url');
		node['exit-node'] = uci.get('nikkic', 'mixin', 'tailscale_exit_node');
		node['accept-routes'] = uci_bool(uci.get('nikkic', 'mixin', 'tailscale_accept_routes'));
		node['ephemeral'] = uci_bool(uci.get('nikkic', 'mixin', 'tailscale_ephemeral'));
	}
}

config['allow-lan'] = uci_bool(uci.get('nikkic', 'mixin', 'allow_lan'));
config['port'] = uci_int(uci.get('nikkic', 'mixin', 'http_port'));
config['socks-port'] = uci_int(uci.get('nikkic', 'mixin', 'socks_port'));
config['mixed-port'] = uci_int(uci.get('nikkic', 'mixin', 'mixed_port'));
config['redir-port'] = uci_int(uci.get('nikkic', 'mixin', 'redir_port'));
config['tproxy-port'] = uci_int(uci.get('nikkic', 'mixin', 'tproxy_port'));

if (uci_bool(uci.get('nikkic', 'mixin', 'authentication'))) {
	config['authentication'] = [];
	uci.foreach('nikkic', 'authentication', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		push(config['authentication'], `${section.username}:${section.password}`);
	});
}

config['tun'] = {};
config['tun']['enable'] = uci_bool(uci.get('nikkic', 'mixin', 'tun_enabled'));
config['tun']['device'] = uci.get('nikkic', 'mixin', 'tun_device');
config['tun']['mtu'] = uci_int(uci.get('nikkic', 'mixin', 'tun_mtu'));
if (uci_bool(uci.get('nikkic', 'mixin', 'tun_dns_hijack'))) {
	config['tun']['dns-hijack'] = uci_array(uci.get('nikkic', 'mixin', 'tun_dns_hijacks'));
}

config['dns'] = {};
config['dns']['enable'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_enabled'));
config['dns']['cache-algorithm'] = uci.get('nikkic', 'mixin', 'dns_cache_algorithm');
config['dns']['listen'] = uci.get('nikkic', 'mixin', 'dns_listen');
config['dns']['ipv6'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_ipv6'));
config['dns']['enhanced-mode'] = uci.get('nikkic', 'mixin', 'dns_mode');
config['dns']['fake-ip-range'] = uci.get('nikkic', 'mixin', 'fake_ip_range');
config['dns']['fake-ip-range6'] = uci.get('nikkic', 'mixin', 'fake_ip6_range');
config['dns']['fake-ip-ttl'] = uci_int(uci.get('nikkic', 'mixin', 'fake_ip_ttl'));
if (uci_bool(uci.get('nikkic', 'mixin', 'fake_ip_filter'))) {
	config['dns']['fake-ip-filter'] = uci_array(uci.get('nikkic', 'mixin', 'fake_ip_filters'));
}
config['dns']['fake-ip-filter-mode'] = uci.get('nikkic', 'mixin', 'fake_ip_filter_mode');

config['dns']['respect-rules'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_respect_rules'));
config['dns']['prefer-h3'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_doh_prefer_http3'));
config['dns']['use-system-hosts'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_system_hosts'));
config['dns']['use-hosts'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_hosts'));
if (uci_bool(uci.get('nikkic', 'mixin', 'hosts'))) {
	config['hosts'] = {};
	uci.foreach('nikkic', 'hosts', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		config['hosts'][section.domain_name] = uci_array(section.ip);
	});
}
if (uci_bool(uci.get('nikkic', 'mixin', 'dns_nameserver'))) {
	config['dns']['default-nameserver'] = [];
	config['dns']['proxy-server-nameserver'] = [];
	config['dns']['direct-nameserver'] = [];
	config['dns']['nameserver'] = [];
	config['dns']['fallback'] = [];
	uci.foreach('nikkic', 'nameserver', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		push(config['dns'][section.type], ...uci_array(section.nameserver));
	})
}
if (uci_bool(uci.get('nikkic', 'mixin', 'dns_proxy_server_nameserver_policy'))) {
	config['dns']['proxy-server-nameserver-policy'] = {};
	uci.foreach('nikkic', 'proxy_server_nameserver_policy', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		config['dns']['proxy-server-nameserver-policy'][section.matcher] = uci_array(section.nameserver);
	});
}
config['dns']['direct-nameserver-follow-policy'] = uci_bool(uci.get('nikkic', 'mixin', 'dns_direct_nameserver_follow_policy'));
if (uci_bool(uci.get('nikkic', 'mixin', 'dns_nameserver_policy'))) {
	config['dns']['nameserver-policy'] = {};
	uci.foreach('nikkic', 'nameserver_policy', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		config['dns']['nameserver-policy'][section.matcher] = uci_array(section.nameserver);
	});
}

config['sniffer'] = {};
config['sniffer']['enable'] = uci_bool(uci.get('nikkic', 'mixin', 'sniffer'));
config['sniffer']['force-dns-mapping'] = uci_bool(uci.get('nikkic', 'mixin', 'sniffer_sniff_dns_mapping'));
config['sniffer']['parse-pure-ip'] = uci_bool(uci.get('nikkic', 'mixin', 'sniffer_sniff_pure_ip'));
if (uci_bool(uci.get('nikkic', 'mixin', 'sniffer_force_domain_name'))) {
	config['sniffer']['force-domain'] = uci_array(uci.get('nikkic', 'mixin', 'sniffer_force_domain_names'));
}
if (uci_bool(uci.get('nikkic', 'mixin', 'sniffer_ignore_domain_name'))) {
	config['sniffer']['skip-domain'] = uci_array(uci.get('nikkic', 'mixin', 'sniffer_ignore_domain_names'));
}
if (uci_bool(uci.get('nikkic', 'mixin', 'sniffer_sniff'))) {
	config['sniffer']['sniff'] = {};
	config['sniffer']['sniff']['HTTP'] = {};
	config['sniffer']['sniff']['TLS'] = {};
	config['sniffer']['sniff']['QUIC'] = {};
	uci.foreach('nikkic', 'sniff', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		config['sniffer']['sniff'][section.protocol]['port'] = uci_array(section.port);
		config['sniffer']['sniff'][section.protocol]['override-destination'] = uci_bool(section.overwrite_destination);
	});
}

config['profile'] = {};
config['profile']['store-selected'] = uci_bool(uci.get('nikkic', 'mixin', 'selection_cache'));
config['profile']['store-fake-ip'] = uci_bool(uci.get('nikkic', 'mixin', 'fake_ip_cache'));

if (uci_bool(uci.get('nikkic', 'mixin', 'rule_provider'))) {
	config['rule-providers'] = {};
	uci.foreach('nikkic', 'rule_provider', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		if (section.type == 'http') {
			config['rule-providers'][section.name] = {
				type: section.type,
				url: section.url,
				proxy: section.node,
				size_limit: section.file_size_limit,
				format: section.file_format,
				behavior: section.behavior,
				interval: section.update_interval,
			}
		} else if (section.type == 'file') {
			config['rule-providers'][section.name] = {
				type: section.type,
				path: section.file_path,
				format: section.file_format,
				behavior: section.behavior,
			}
		}
	})
}
if (uci_bool(uci.get('nikkic', 'mixin', 'rule'))) {
	config['nikkic-rules'] = [];
	uci.foreach('nikkic', 'rule', (section) => {
		if (!uci_bool(section.enabled)) {
			return;
		}
		const rule = [ section.type, section.matcher, section.node, uci_bool(section.no_resolve) ? 'no-resolve' : null ];
		push(config['nikkic-rules'], join(',', filter(rule, (item) => item != null && item != '')));
	})
}

config['geox-url'] = {};
config['geox-url']['geosite'] = uci.get('nikkic', 'mixin', 'geosite_url');
config['geox-url']['mmdb'] = uci.get('nikkic', 'mixin', 'geoip_mmdb_url');
config['geox-url']['asn'] = uci.get('nikkic', 'mixin', 'geoip_asn_url');
config['geo-auto-update'] = uci_bool(uci.get('nikkic', 'mixin', 'geox_auto_update'));
config['geo-update-interval'] = uci_int(uci.get('nikkic', 'mixin', 'geox_update_interval'));

print(trim_all(config));