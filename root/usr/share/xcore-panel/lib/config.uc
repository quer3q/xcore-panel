import { cursor } from 'uci';

// Loads /etc/config/xcore-panel (or $XCORE_PANEL_CONFDIR/xcore-panel) with defaults. Comment and blank matches are dropped.

const DEF = {
	mode: 'rule', lan_ifname: 'br-lan', force_dns: '1', default_target: 'direct',
	tproxy_port: '10810', dns_port: '5300', tproxy_mark: '0x00000100', route_table: '100',
	fakedns_pool: '198.18.0.0/15', dns_direct: '127.0.0.1:53', fakedns: '1', killswitch: '1',
	mem_guard: '1', mem_limit: '300', handshake: '15', conn_idle: '120', log_core: '0', log_access: '0', log_dns: '0',
	geo_auto: '1', sub_auto: '1', restart_auto: '0'
};

function list(v) {
	return type(v) == 'array' ? v : v != null ? [v] : [];
}

function load() {
	let all = cursor(getenv('XCORE_PANEL_CONFDIR') || null).get_all('xcore-panel') || {};
	let cfg = { g: { ...DEF }, nodes: {}, norder: [], bals: {}, rules: [], acls: [] };
	for (let s in sort(values(all), (a, b) => a['.index'] - b['.index'])) {
		let t = s['.type'], id = s['.name'];
		if (t == 'general') cfg.g = { ...DEF, ...s };
		else if (t == 'node') { cfg.nodes[id] = s; push(cfg.norder, id); }
		else if (t == 'balancer') cfg.bals[id] = s;
		else if (t == 'acl')
			push(cfg.acls, { id: id, name: s.name || id, enabled: s.enabled != '0', target: s.target || 'rules', block_quic: s.block_quic != '0', source: list(s.source) });
		else if (t == 'rule')
			push(cfg.rules, { id: id, name: s.name || id, enabled: s.enabled != '0', target: s.target || 'direct',
				mark: s.mark, network: s.network || 'tcp,udp', block_quic: s.block_quic != '0', match: filter(list(s.match), (m) => trim(m) != '' && substr(trim(m), 0, 1) != '#') });
	}
	cfg.g.asset_dir = '/usr/share/xcore-panel/geo'; // not a UCI option
	return cfg;
}

// '' is no mark (0); null means unparsable.
function markval(s) {
	if (s == null || s == '') return 0;
	if (!match(s, /^0[xX][0-9a-fA-F]{1,8}$/)) return null;
	return hex(substr(s, 2));
}

// Plain Direct without a mark stays in the kernel; the rest needs xray.
function needs_xray(target, mark) {
	return target != 'direct' || !!markval(mark);
}

// Splits a rule's matches by xray rule field.
function split_matches(ms) {
	let r = { domain: [], ip: [], protocol: [] };
	for (let m in ms) {
		if (index(m, 'geoip:') == 0 || match(m, /^[0-9.:]+(\/[0-9]+)?$/)) push(r.ip, m);
		else if (index(m, 'protocol:') == 0) push(r.protocol, substr(m, 9));
		else push(r.domain, m);
	}
	return r;
}

// Enabled ACLs sharing a node/balancer/block target (and QUIC flag) share one extra tproxy inbound.
// shortcut: fixed offset, make it an option if it clashes
function acl_groups(cfg) {
	let r = { list: [], of: {} }, idx = {};
	for (let a in cfg.acls) {
		if (!a.enabled || a.target in ['rules', 'bypass']) continue;
		let q = a.target != 'block' && a.block_quic, k = a.target + '/' + q;
		if (idx[k] == null) {
			idx[k] = length(r.list);
			push(r.list, { target: a.target, quic: q, tag: 'acl-' + idx[k], port: +cfg.g.tproxy_port + 10 + idx[k] });
		}
		r.of[a.id] = r.list[idx[k]];
	}
	return r;
}

export { acl_groups, load, list, markval, needs_xray, split_matches };
