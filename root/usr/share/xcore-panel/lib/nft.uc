import { cidrs } from 'geodat';
import { readfile } from 'fs';
import { markval, needs_xray, split_matches, acl_groups } from 'config';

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

// nft match strings for an ACL's sources (validated by check); nft merges overlapping set elements
function acl_src(a) {
	let mac = filter(a.source, (s) => index(s, ':') >= 0), ip = filter(a.source, (s) => index(s, ':') < 0), r = [];
	if (length(mac)) push(r, `ether saddr { ${join(', ', mac)} }`);
	if (length(ip)) push(r, `ip saddr { ${join(', ', ip)} }`);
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
	let acls = filter(cfg.acls, (a) => a.enabled), gr = acl_groups(cfg);
	let gl = (a, act) => map(acl_src(a), (m) => `\t\t${lan} ${m} ${act}\n`);
	// with ACLs the global bodies live in regular chains so ACL lines can goto them in order
	let chain = (name, hook, body, acl) => `\tchain ${name} {\n${hook ? `\t\ttype ${hook}; policy accept;\n` : ''}${acl}${body}\t}\n`;
	let dns = `\t\t${lan} meta l4proto { tcp, udp } th dport 53 redirect to :${g.dns_port}\n`;
	let rej = `\t\t${lan} tcp dport 853 reject with tcp reset\n\t\t${lan} udp dport 853 reject\n` +
		`\t\t${lan} ip daddr @doh4 tcp dport 443 reject with tcp reset\n\t\t${lan} ip daddr @doh4 udp dport 443 reject\n`;
	let top = `\t\t${lan} meta l4proto tcp socket transparent 1 meta mark set ${mark} accept\n` + // tcp only: for udp it hands client packets to xray's reply socket, which never reads them
		// mangle runs before the dstnat DNS redirect
		`\t\t${lan} meta l4proto { tcp, udp } th dport 53 return\n`;
	// leave DoT/DoQ and known DoH to the forward rejects; tproxy would take them first in all mode
	if (force)
		top += `\t\t${lan} meta l4proto { tcp, udp } th dport 853 return\n\t\t${lan} ip daddr @doh4 th dport 443 return\n`;
	let dst = [...(g.fakedns != '0' ? [`ip daddr ${g.fakedns_pool}`] : []), all ? 'ip daddr != @bypass4' : 'ip daddr @proxy4'];
	let pre = '';
	for (let m in dst)
		for (let p in ['tcp', 'udp'])
			pre += `\t\t${lan} ${m} meta l4proto ${p} meta mark set ${mark} tproxy ip to 127.0.0.1:${g.tproxy_port} accept\n`;
	let ad = '', ar = '', ap = '';
	for (let a in acls) {
		let byp = a.target == 'bypass', grp = gr.of[a.id];
		ad += join('', gl(a, byp ? 'return' : 'goto dns_g'));
		ar += join('', gl(a, byp ? 'return' : 'goto rej_g'));
		if (byp) ap += join('', gl(a, 'return'));
		else if (a.target == 'rules') ap += join('', gl(a, 'goto pre_g'));
		else for (let m in acl_src(a)) {
			// the pool first: a custom pool may sit inside @bypass4
			for (let d in [...(g.fakedns != '0' ? [`ip daddr ${g.fakedns_pool}`] : []), 'ip daddr != @bypass4'])
				for (let p in ['tcp', 'udp'])
					ap += `		${lan} ${m} ${d} meta l4proto ${p} meta mark set ${mark} tproxy ip to 127.0.0.1:${grp.port} accept\n`;
			// tproxy takes only tcp and udp: Block must drop the rest (ICMP) too
			if (a.target == 'block') ap += `		${lan} ${m} ip daddr != @bypass4 drop\n`;
			ap += `		${lan} ${m} return\n`;
		}
	}
	let hd = (n, h) => `${n == 'dns' ? 'nat' : 'filter'} hook ${h}`;
	if (length(acls)) {
		t += chain('dns_g', null, dns, '') + chain('dns', hd('dns', 'prerouting priority dstnat - 5'), '\t\tgoto dns_g\n', ad);
		if (force) t += chain('rej_g', null, rej, '') + chain('rej', hd('rej', 'forward priority filter - 5'), '\t\tgoto rej_g\n', ar);
		t += chain('pre_g', null, pre, '') + chain('pre', hd('pre', 'prerouting priority mangle - 5'), '\t\tgoto pre_g\n', top + ap);
		return t + '}\n';
	}
	t += chain('dns', hd('dns', 'prerouting priority dstnat - 5'), dns, '');
	if (force) t += chain('rej', hd('rej', 'forward priority filter - 5'), rej, '');
	return t + chain('pre', hd('pre', 'prerouting priority mangle - 5'), pre, top) + '}\n';
}

export { build, acl_src };
