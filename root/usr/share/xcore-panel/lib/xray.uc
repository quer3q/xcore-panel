import { parse } from 'links';
import { markval, needs_xray, list, split_matches, acl_groups } from 'config';

// Builds the xray config object from the loaded UCI config.

function hostport(s) {
	let i = rindex(s, ':');
	return { address: substr(s, 0, i), port: +substr(s, i + 1) };
}

// Real-IP lookups for xray's own outbounds sit right after the FakeDNS entry of the same
// names: FakeDNS answers LAN clients, outbounds skip it and use the next entry.
// rules: used rules with .t (route fields) and .proxy; dt/dproxy: default target and its proxy flag.
function dns_servers(cfg, rules, defneed, dt, dproxy) {
	let g = cfg.g, rd = g.remote_dns;
	let remote = rd ? hostport(index(rd, ':') >= 0 ? rd : rd + ':53') : null;
	let fk = g.fakedns != '0';
	let fake = (d) => ({ address: 'fakedns', domains: d, skipFallback: true });
	let direct = (d) => ({ ...hostport(g.dns_direct), domains: d, skipFallback: true });
	let route = [], tags = {};
	// remote_dns queried through the rule's own target
	let via = (t, d) => {
		let k = t.outboundTag || t.balancerTag;
		if (!tags[k]) { tags[k] = 'dns-' + k; push(route, { type: 'field', inboundTag: [tags[k]], ...t }); }
		return d ? { ...remote, domains: d, skipFallback: true, tag: tags[k] } : { ...remote, tag: tags[k] };
	};
	let lan = ['domain:lan', 'domain:10.in-addr.arpa', 'domain:168.192.in-addr.arpa'];
	for (let i = 16; i < 32; i++) push(lan, `domain:${i}.172.in-addr.arpa`);
	let srv = [{ address: '127.0.0.1', port: 53, domains: lan, skipFallback: true }];
	let last_key, last;
	for (let r in rules) {
		let d = split_matches(r.match).domain;
		if (!length(d)) continue;
		let key, pair;
		if (!needs_xray(r.target, r.mark)) { key = 'direct'; pair = [direct(d)]; }
		else if (r.t.outboundTag == 'block') { key = 'fake'; pair = [fake(d)]; }
		else if (!r.proxy) { key = 'fake-direct'; pair = [fake(d), direct(d)]; }
		else if (remote) { key = 'fake-' + (r.t.outboundTag || r.t.balancerTag); pair = [fake(d), via(r.t, d)]; }
		else { key = 'fake'; pair = [fake(d)]; }
		// without FakeDNS the names resolve to real IPs
		if (!fk) pair = filter(pair, (s) => s.address != 'fakedns');
		if (!length(pair)) pair = [direct(d)];
		if (key == last_key) for (let s in last) s.domains = [...s.domains, ...d];
		else { for (let s in pair) push(srv, s); last = pair; }
		last_key = key;
	}
	if (!defneed) push(srv, hostport(g.dns_direct));
	else {
		if (fk) push(srv, { address: 'fakedns' });
		if (remote && dproxy) push(srv, via(dt, null));
		else if (!fk) push(srv, hostport(g.dns_direct));
	}
	return { servers: srv, route: route };
}

function build(cfg, problems) {
	let g = cfg.g, all = g.mode == 'all';
	let outs = [], have = {}, balancers = [], selectors = [], bselectors = [], obs, bobs;
	let add = (o) => { if (!have[o.tag]) { have[o.tag] = true; push(outs, o); } return o.tag; };
	let err = (rule, msg) => { push(problems, { level: 'error', rule: rule, msg: msg }); return null; };
	let withmark = (o, m) => { if (m) { let ss = o.streamSettings || {}; o.streamSettings = { ...ss, sockopt: { ...(ss.sockopt || {}), mark: m } }; } return o; };
	let direct = (tag, m) => withmark({ tag: tag, protocol: 'freedom', streamSettings: { sockopt: { domainStrategy: 'UseIPv4' } } }, m);
	push(outs, direct('direct'), { tag: 'block', protocol: 'blackhole' }, { tag: 'dns-out', protocol: 'dns', settings: {
		// level 1 has a short connIdle (policy below): each LAN query otherwise holds a session for minutes
		// A/AAAA go to the built-in DNS; HTTPS/SVCB stay empty (ipv4hint would bypass FakeDNS); the rest goes to dnsmasq
		userLevel: 1, rules: [{ qType: '1,28', action: 'hijack' }, { qType: 65, action: 'return' }, { action: 'direct' }] } });
	let suffix = (m) => m ? sprintf('-m%x', m) : '';

	function node(sec, m, tag, rname) {
		let n = cfg.nodes[sec];
		if (!n) return null;
		let p = parse(n.link || '');
		if (p.error) return err(rname, `node ${sec}: ${p.error}`);
		let ob = { ...p.outbound, tag: tag ?? 'node-' + sec + suffix(m) };
		// send the server an IP from remote_dns instead of the name
		if (g.remote_dns) ob.targetStrategy = 'UseIPv4';
		return add(withmark(ob, m));
	}

	function balancer(sec, m, rname) {
		let b = cfg.bals[sec], st = b?.strategy || 'random';
		if (!b) return null;
		if (!(st in ['random', 'roundRobin', 'leastPing', 'leastLoad'])) return err(rname, `balancer ${sec}: bad strategy`);
		// one balancer per tag: several rules and ACLs may point at it
		let tag = 'bal-' + sec + suffix(m);
		if (length(filter(balancers, (x) => x.tag == tag))) return tag;
		// marked clones use another prefix: selectors match by prefix
		let pre = m ? sprintf('balm%x-%s-', m, sec) : `bal-${sec}-`, k = 0;
		for (let id in list(b.node))
			if (cfg.nodes[id] && node(id, m, pre + (++k), rname)) continue;
		if (!k) return err(rname, `balancer ${sec} has no nodes`);
		let bal = { tag: tag, selector: [pre], strategy: { type: st } };
		if (b.fallback) bal.fallbackTag = node(b.fallback, m, null, rname);
		let url = b.probe_url || 'https://www.google.com/generate_204', iv = b.probe_interval || '5m';
		// shortcut: one observatory per kind, probe settings of the first such balancer; give each its own if they must differ
		if (st == 'leastPing') {
			obs ??= { probeUrl: url, probeInterval: iv };
			push(selectors, pre);
		} else if (st == 'leastLoad') {
			bobs ??= { pingConfig: { destination: url, interval: iv, connectivity: '', timeout: '5s', sampling: 2 } };
			push(bselectors, pre);
			bal.strategy.settings = {};
			if (b.expected != null) bal.strategy.settings.expected = +b.expected;
			if (b.tolerance != null) bal.strategy.settings.tolerance = +b.tolerance / 100.0;
		}
		push(balancers, bal);
		return tag;
	}

	// Returns { t: routing target fields, proxy }, or null (a problem is already recorded).
	function resolve(t, mark, rname) {
		let m = markval(mark) || 0, p = split(t, ':', 2), tag;
		if (t == 'block') return { t: { outboundTag: 'block' }, proxy: false };
		if (t == 'direct')
			return { t: { outboundTag: m ? add(direct('direct' + suffix(m), m)) : 'direct' }, proxy: false };
		if (p[0] == 'node') tag = node(p[1], m, null, rname);
		else if (p[0] == 'balancer') {
			tag = balancer(p[1], m, rname);
			return tag ? { t: { balancerTag: tag }, proxy: true } : null;
		}
		return tag ? { t: { outboundTag: tag }, proxy: true } : null;
	}

	// xray's own queries to numa and dnsmasq must not follow the default target
	let rr = [{ type: 'field', inboundTag: ['dns-in'], outboundTag: 'dns-out' }, { type: 'field', ip: ['127.0.0.0/8'], outboundTag: 'direct' }];
	let used = [], ag = acl_groups(cfg).list;
	// ACL targets sit before user rules: the Routing tab is skipped for these devices
	for (let x in ag) {
		let res = resolve(x.target, '', 'ACL');
		if (!res) continue;
		if (x.quic && res.proxy) push(rr, { type: 'field', inboundTag: [x.tag], network: 'udp', port: '443', outboundTag: 'block' });
		push(rr, { type: 'field', inboundTag: [x.tag], network: 'tcp,udp', ...res.t });
	}
	for (let r in cfg.rules) {
		if (!r.enabled) continue;
		let res = resolve(r.target, r.mark, r.name);
		if (!res) continue;
		let t = res.t;
		push(used, { ...r, t: t, proxy: res.proxy });
		let s = split_matches(r.match);
		// QUIC inside a TCP tunnel is slow: drop it so browsers fall back to TCP at once
		if (r.block_quic && res.proxy && index(r.network, 'udp') >= 0)
			for (let k in ['domain', 'ip'])
				if (length(s[k])) push(rr, { type: 'field', [k]: s[k], network: 'udp', port: '443', outboundTag: 'block' });
		for (let k in ['domain', 'ip', 'protocol'])
			if (length(s[k])) push(rr, { type: 'field', [k]: s[k], network: r.network, ...t });
	}
	let dres = resolve(g.default_target, '', 'default_target') || { t: { outboundTag: 'direct' }, proxy: false }, dt = dres.t;
	push(rr, { type: 'field', network: 'tcp,udp', ...dt });

	let defneed = g.default_target != 'direct';
	// no disableFallbackIfMatch: freedom skips FakeDNS and must fall back to dns_direct
	let ds = dns_servers(cfg, used, defneed, dt, dres.proxy);
	// DNS-module queries must hit their route rules before any rule matching 8.8.8.8 and the like
	rr = [rr[0], ...ds.route, ...slice(rr, 1)];
	let dns = { servers: ds.servers, queryStrategy: 'UseIPv4' };
	if (g.force_dns == '1')
		dns.hosts = { 'geosite:category-doh': '#3', 'full:use-application-dns.net': '#3' };

	// shorter than xray's 60 s / 300 s defaults: stuck and idle connections free their goroutines sooner
	let secs = (v, def, lo, hi) => { let n = +v; return n >= lo && n <= hi ? n : def; };
	let policy = { levels: { '0': { handshake: secs(g.handshake, 15, 4, 60), connIdle: secs(g.conn_idle, 120, 30, 600) }, '1': { handshake: 4, connIdle: 5 } },
		system: { statsOutboundUplink: true, statsOutboundDownlink: true } };
	let fk = g.fakedns != '0', sniff = [...(all ? ['http', 'tls', 'quic'] : []), ...(fk ? ['fakedns'] : [])];
	let c = {
		// access log is one line per connection and DNS query: off unless asked for
		log: { loglevel: g.log_core == '1' ? 'warning' : 'none', access: g.log_access == '1' ? '' : 'none', dnsLog: g.log_dns == '1' },
		policy: policy,
		// per-outbound byte counters for the status header, read from /debug/vars
		// shortcut: fixed port, make it a setting if it ever clashes
		stats: {},
		metrics: { tag: 'metrics', listen: '127.0.0.1:10812' },
		inbounds: [
			{ tag: 'tproxy', listen: '127.0.0.1', port: +g.tproxy_port, protocol: 'tunnel',
				settings: { allowedNetwork: 'tcp,udp', followRedirect: true },
				streamSettings: { sockopt: { tproxy: 'tproxy' } },
				// routeOnly: a sniffed name must not replace the IP destination, or IP rules are skipped
				sniffing: { enabled: length(sniff) > 0, destOverride: sniff, routeOnly: all } },
			...map(ag, (x) => ({ tag: x.tag, listen: '127.0.0.1', port: x.port, protocol: 'tunnel',
				settings: { allowedNetwork: 'tcp,udp', followRedirect: true },
				streamSettings: { sockopt: { tproxy: 'tproxy' } },
				sniffing: { enabled: length(sniff) > 0, destOverride: sniff, routeOnly: all } })),
			{ tag: 'dns-in', listen: '0.0.0.0', port: +g.dns_port, protocol: 'tunnel',
				settings: { allowedNetwork: 'tcp,udp', rewriteAddress: '127.0.0.1', rewritePort: 53 } }
		],
		outbounds: outs,
		routing: { domainStrategy: 'AsIs', rules: rr },
		dns: dns,
		...(fk ? { fakedns: [{ ipPool: g.fakedns_pool, poolSize: 65535 }] } : {})
	};
	if (length(balancers)) c.routing.balancers = balancers;
	if (obs) c.observatory = { subjectSelector: selectors, ...obs };
	if (bobs) c.burstObservatory = { subjectSelector: bselectors, ...bobs };
	return c;
}

export { build };
