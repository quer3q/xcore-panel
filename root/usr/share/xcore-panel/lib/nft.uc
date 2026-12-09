import { cidrs } from 'geodat';
import { readfile } from 'fs';
import { markval, needs_xray, split_matches } from 'config';

// Builds the nft file: it replaces table inet xcore_panel atomically.

const BYPASS = ['0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16', '172.16.0.0/12',
	'192.0.0.0/24', '192.0.2.0/24', '192.168.0.0/16', '198.51.100.0/24', '203.0.113.0/24', '224.0.0.0/4', '240.0.0.0/4'];

function set(name, els) {
	let s = `\tset ${name} {\n\t\ttype ipv4_addr\n\t\tflags interval\n\t\tauto-merge\n`;
	if (length(els)) s += `\t\telements = {\n\t\t\t${join(',\n\t\t\t', els)}\n\t\t}\n`;
	return s + '\t}\n';
}

function doh_list() {
	let r = [];
	for (let l in split(readfile(getenv('XCORE_PANEL_DOH4') || '/usr/share/xcore-panel/doh4.txt') ?? '', '\n')) {
		l = trim(replace(l, /#.*/, ''));
		if (l != '') push(r, l);
	}
	return r;
}

function build(cfg, problems) {
	let g = cfg.g, all = g.mode == 'all', force = g.force_dns == '1';
	let lan = `iifname "${g.lan_ifname}"`, mark = sprintf('0x%08x', markval(g.tproxy_mark));
	let proxy = [];
	if (!all)
		for (let r in cfg.rules) {
			if (!r.enabled || !needs_xray(r.target, r.mark)) continue;
			for (let m in split_matches(r.match).ip) {
				if (index(m, 'geoip:!') == 0) continue; // reported by check
				if (index(m, 'geoip:') == 0) {
					let c = cidrs(g.asset_dir + '/geoip.dat', substr(m, 6));
					if (c == null) push(problems, { level: 'error', rule: r.name, msg: `geoip code not found: ${m}` });
					else push(proxy, ...c);
				} else if (index(m, ':') < 0) push(proxy, m);
			}
		}
	let t = 'add table inet xcore_panel\ndelete table inet xcore_panel\ntable inet xcore_panel {\n';
	t += set('proxy4', proxy) + set('bypass4', BYPASS);
	if (force) t += set('doh4', doh_list());
	t += `\tchain dns {\n\t\ttype nat hook prerouting priority dstnat - 5; policy accept;\n`;
	t += `\t\t${lan} meta l4proto { tcp, udp } th dport 53 redirect to :${g.dns_port}\n\t}\n`;
	if (force) {
		t += `\tchain rej {\n\t\ttype filter hook forward priority filter - 5; policy accept;\n`;
		t += `\t\t${lan} tcp dport 853 reject with tcp reset\n\t\t${lan} udp dport 853 reject\n`;
		t += `\t\t${lan} ip daddr @doh4 tcp dport 443 reject with tcp reset\n\t\t${lan} ip daddr @doh4 udp dport 443 reject\n\t}\n`;
	}
	t += `\tchain pre {\n\t\ttype filter hook prerouting priority mangle - 5; policy accept;\n`;
	// tcp only: for udp it hands client packets to xray's reply socket, which never reads them
	t += `\t\t${lan} meta l4proto tcp socket transparent 1 meta mark set ${mark} accept\n`;
	// mangle runs before the dstnat DNS redirect
	t += `\t\t${lan} meta l4proto { tcp, udp } th dport 53 return\n`;
	// leave DoT/DoQ and known DoH to the forward rejects; tproxy would take them first in all mode
	if (force)
		t += `\t\t${lan} meta l4proto { tcp, udp } th dport 853 return\n\t\t${lan} ip daddr @doh4 th dport 443 return\n`;
	let dst = [...(g.fakedns != '0' ? [`ip daddr ${g.fakedns_pool}`] : []), all ? 'ip daddr != @bypass4' : 'ip daddr @proxy4'];
	for (let m in dst)
		for (let p in ['tcp', 'udp'])
			t += `\t\t${lan} ${m} meta l4proto ${p} meta mark set ${mark} tproxy ip to 127.0.0.1:${g.tproxy_port} accept\n`;
	return t + '\t}\n}\n';
}

export { build };
