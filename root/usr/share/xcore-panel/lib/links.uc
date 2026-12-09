// Share links <-> fields <-> xray outbound objects. parse() and build() meet in `fields`;
// outbound() is the only place that checks fields and turns them into xray config.

const STREAM = ['vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http'];
const SCHEMES = { vless: 'vless', vmess: 'vmess', trojan: 'trojan', ss: 'shadowsocks', hysteria2: 'hysteria', hy2: 'hysteria',
	socks: 'socks', socks5: 'socks', http: 'http', https: 'http', wireguard: 'wireguard', wg: 'wireguard', masque: 'masque' };
const NET = { tcp: 'raw', raw: 'raw', xhttp: 'xhttp', splithttp: 'xhttp', ws: 'ws', websocket: 'ws', grpc: 'grpc',
	httpupgrade: 'httpupgrade', kcp: 'kcp', mkcp: 'kcp' };
const TN = { raw: 'RAW', xhttp: 'XHTTP', ws: 'WebSocket', grpc: 'gRPC', httpupgrade: 'HttpUpgrade', kcp: 'mKCP' };
const SN = { tls: 'TLS', reality: 'REALITY' };
// [field, link query key]
const TLSQ = [['sni', 'sni'], ['fp', 'fp'], ['alpn', 'alpn'], ['ech', 'ech']];
const SQ = [...TLSQ, ['pin', 'pcs'], ['pbk', 'pbk'], ['sid', 'sid'], ['spx', 'spx'], ['mldsa', 'pqv'], ['host', 'host'], ['path', 'path'],
	['mode', 'mode'], ['extra', 'extra'], ['service_name', 'serviceName'], ['header', 'headerType'], ['seed', 'seed'], ['kcp_mtu', 'mtu'],
	['flow', 'flow'], ['encryption', 'encryption']];
const HQ = [...TLSQ, ['pin', 'pinSHA256'], ['obfs', 'obfs'], ['obfs_password', 'obfs-password'], ['hop', 'mport'], ['hop_interval', 'hop-interval'], ['up', 'up'], ['down', 'down']];
const WQ = [['peer_public_key', 'publickey'], ['psk', 'presharedkey'], ['local_address', 'address'], ['mtu', 'mtu'], ['reserved', 'reserved'],
	['keepalive', 'keepalive'], ['remote_dns', 'dns']];
const MQ = [...TLSQ, ['pin', 'pcs'], ['masque_path', 'path'], ['remote_dns', 'dns']];

function unpct(s) {
	return replace(s, /%([0-9a-fA-F]{2})/g, (m, h) => chr(hex(h)));
}

function pct(s) {
	let r = '';
	for (let i = 0; i < length(s); i++) {
		let c = substr(s, i, 1);
		r += match(c, /^[A-Za-z0-9._~-]$/) ? c : sprintf('%%%02X', ord(c));
	}
	return r;
}

// URL-safe alphabet, optional padding
function unb64(s) {
	s = replace(replace(replace(s, /-/g, '+'), /_/g, '/'), /=+$/, '');
	while (length(s) % 4) s += '=';
	return b64dec(s);
}

function b64url(s) {
	return replace(replace(replace(b64enc(s), /=+$/, ''), /\+/g, '-'), /\//g, '_');
}

function parse_query(q) {
	let r = {};
	for (let kv in split(q, '&')) {
		let i = index(kv, '=');
		if (i < 0) continue;
		r[unpct(substr(kv, 0, i))] = unpct(substr(kv, i + 1));
	}
	return r;
}

function set(o, k, v) {
	if (v != null && v != '') o[k] = v;
}

function isint(v, lo, hi) {
	v = +v;
	return v >= lo && v <= hi && v == int(v);
}

function csv(s) {
	return filter(map(split(s, ','), (x) => trim(x)), length);
}

function fill(f, q, tbl) {
	for (let kv in tbl) set(f, kv[0], q[kv[1]]);
}

function query(f, tbl) {
	let p = [];
	for (let kv in tbl)
		if (f[kv[0]] != null && f[kv[0]] != '') push(p, `${kv[1]}=${pct('' + f[kv[0]])}`);
	return join('&', p);
}

function tls(f) {
	let t = {};
	set(t, 'serverName', f.sni);
	set(t, 'fingerprint', f.fp);
	if (f.alpn) t.alpn = csv(f.alpn);
	set(t, 'pinnedPeerCertSha256', f.pin);
	set(t, 'echConfigList', f.ech);
	return t;
}

function stream(f) {
	let net = f.network || 'raw', sec = f.security || 'none', h = f.header;
	if (!(net in TN)) return { error: 'unsupported transport' };
	if (!(sec in ['none', 'tls', 'reality'])) return { error: 'unsupported security' };
	if (sec == 'reality' && !(f.protocol in ['vless', 'trojan'])) return { error: 'reality needs vless or trojan' };
	if (sec == 'none' && f.protocol == 'trojan') return { error: 'trojan needs tls or reality' };
	let s = { network: net == 'raw' ? 'tcp' : net, security: sec };

	if (sec == 'tls') s.tlsSettings = tls(f);
	else if (sec == 'reality') {
		if (!f.pbk) return { error: 'reality needs a public key' }; // xray rejects an empty one
		s.realitySettings = { publicKey: f.pbk };
		set(s.realitySettings, 'serverName', f.sni);
		set(s.realitySettings, 'fingerprint', f.fp);
		set(s.realitySettings, 'shortId', f.sid);
		set(s.realitySettings, 'spiderX', f.spx);
		set(s.realitySettings, 'mldsa65Verify', f.mldsa);
	}

	if (net == 'raw' || net == 'kcp') {
		if (h && !(h in (net == 'raw' ? ['none', 'http'] : ['none', 'srtp', 'utp', 'wechat-video', 'dtls', 'wireguard', 'dns'])))
			return { error: 'unsupported header' };
	}
	if (net == 'raw' && h == 'http') {
		let req = { path: [f.path || '/'] };
		if (f.host) req.headers = { Host: csv(f.host) };
		s.tcpSettings = { header: { type: 'http', request: req } };
	} else if (net == 'ws') s.wsSettings = { path: f.path, host: f.host };
	else if (net == 'grpc') {
		s.grpcSettings = { serviceName: f.service_name };
		if (f.grpc_mode == 'multi') s.grpcSettings.multiMode = true;
	} else if (net == 'httpupgrade') s.httpupgradeSettings = { path: f.path, host: f.host };
	else if (net == 'xhttp') {
		s.xhttpSettings = { path: f.path, host: f.host, mode: f.mode };
		if (f.extra) {
			let x;
			try { x = json(f.extra); } catch (e) { return { error: 'bad xhttp extra' }; }
			if (type(x) != 'object') return { error: 'bad xhttp extra' };
			s.xhttpSettings.extra = x;
		}
	} else if (net == 'kcp') {
		if (f.kcp_mtu) {
			if (!isint(f.kcp_mtu, 576, 1460)) return { error: 'bad mKCP mtu' };
			s.kcpSettings = { mtu: +f.kcp_mtu };
		}
		let hdr = h == 'none' ? '' : h == 'wechat-video' ? 'wechat' : h;
		if (hdr || f.seed) s.finalmask = { udp: [{ type: 'mkcp-legacy', settings: { header: hdr ?? '', value: f.seed ?? '' } }] };
	}
	return { stream: s };
}

function hysteria(f) {
	if (f.obfs && f.obfs != 'salamander') return { error: 'unsupported obfs' };
	if (f.obfs && !f.obfs_password) return { error: 'obfs needs a password' };
	let qp = {}, fm = {};
	for (let k in ['up', 'down'])
		if (f[k] != null && f[k] != '') {
			if (!(+f[k] > 0)) return { error: 'bad ' + k + ' rate' };
			qp[k == 'up' ? 'brutalUp' : 'brutalDown'] = f[k] + ' mbps';
		}
	if (f.hop) {
		if (!match(f.hop, /^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$/)) return { error: 'bad port range' };
		for (let part in split(f.hop, ',')) {
			let e = split(part, '-');
			if (!isint(e[0], 1, 65535) || (e[1] != null && (!isint(e[1], 1, 65535) || +e[1] < +e[0]))) return { error: 'bad port range' };
		}
		if (f.hop_interval && !isint(f.hop_interval, 5, 86400)) return { error: 'bad hop interval' };
		qp.udpHop = { ports: f.hop, interval: +(f.hop_interval || 30) };
	}
	if (f.obfs) fm.udp = [{ type: 'salamander', settings: { password: f.obfs_password } }];
	if (length(qp)) fm.quicParams = qp;
	let s = { network: 'hysteria', security: 'tls', tlsSettings: tls(f), hysteriaSettings: { version: 2, auth: f.password } };
	if (length(fm)) s.finalmask = fm;
	return { stream: s };
}

function masque(f) {
	let hd = {};
	for (let l in split(f.masque_headers ?? '', '\n')) {
		l = trim(l);
		if (l == '') continue;
		let i = index(l, ':');
		if (i < 1) return { error: 'bad header line' };
		hd[trim(substr(l, 0, i))] = trim(substr(l, i + 1));
	}
	let ms = { headers: hd };
	set(ms, 'path', f.masque_path);
	return { stream: { network: 'masque', security: 'tls', tlsSettings: tls(f), masqueSettings: ms } };
}

// fields -> { outbound } or { error }
function outbound(f) {
	let p = f.protocol, port = +f.port, ob = { protocol: p }, r;
	if (!(p in STREAM) && !(p in ['hysteria', 'wireguard', 'masque'])) return { error: 'unsupported protocol' };
	if (!f.address) return { error: 'no server address' };
	if (!isint(port, 1, 65535)) return { error: 'bad port' };
	let need = { vless: 'id', vmess: 'id', trojan: 'password', shadowsocks: 'password', hysteria: 'password', wireguard: 'secret_key' };
	if (need[p] && !f[need[p]]) return { error: `${p} needs ${need[p]}` };
	if (p == 'shadowsocks' && !f.method) return { error: 'shadowsocks needs a method' };
	if (p == 'wireguard' && !f.peer_public_key) return { error: 'wireguard needs a peer public key' };

	if (p in ['hysteria', 'masque']) {
		if (f.security != 'tls') return { error: p + ' needs tls' };
		r = p == 'hysteria' ? hysteria(f) : masque(f);
	} else if (p != 'wireguard') r = stream(f);
	if (r?.error) return r;
	if (r) ob.streamSettings = r.stream;

	let sv = { address: f.address, port: port };
	if (p == 'vless') {
		let u = { id: f.id, encryption: f.encryption || 'none' };
		set(u, 'flow', f.flow);
		ob.settings = { vnext: [{ ...sv, users: [u] }] };
	} else if (p == 'vmess') {
		if (f.vmess_security && !(f.vmess_security in ['auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero'])) return { error: 'bad vmess security' };
		ob.settings = { vnext: [{ ...sv, users: [{ id: f.id, security: f.vmess_security || 'auto' }] }] };
	} else if (p == 'trojan') ob.settings = { servers: [{ ...sv, password: f.password }] };
	else if (p == 'shadowsocks') {
		sv.method = f.method;
		sv.password = f.password;
		if (f.uot == '1') sv.uot = true;
		ob.settings = { servers: [sv] };
	} else if (p == 'socks' || p == 'http') {
		if (f.user) sv.users = [{ user: f.user, pass: f.password ?? '' }];
		ob.settings = { servers: [sv] };
	} else if (p == 'hysteria') ob.settings = { version: 2, ...sv };
	else if (p == 'masque') {
		ob.settings = { ...sv };
		if (f.remote_dns) ob.settings.remoteDNS = csv(f.remote_dns);
	} else {
		let peer = { publicKey: f.peer_public_key, endpoint: `${index(f.address, ':') >= 0 ? '[' + f.address + ']' : f.address}:${port}` };
		set(peer, 'preSharedKey', f.psk);
		// shortcut: always the in-process stack; a kernel TUN needs rp_filter writes and fails in containers (and the test bed), allow it later if speed matters
		ob.settings = { secretKey: f.secret_key, peers: [peer], noKernelTun: true };
		if (f.keepalive) {
			if (!isint(f.keepalive, 0, 65535)) return { error: 'bad keepalive' };
			peer.keepAlive = +f.keepalive;
		}
		if (f.mtu) {
			if (!isint(f.mtu, 576, 65535)) return { error: 'bad mtu' };
			ob.settings.mtu = +f.mtu;
		}
		if (f.local_address) ob.settings.address = csv(f.local_address);
		if (f.reserved) {
			let rs = csv(f.reserved);
			if (length(rs) != 3 || length(filter(rs, (x) => !isint(x, 0, 255)))) return { error: 'reserved is three numbers 0-255' };
			ob.settings.reserved = map(rs, (x) => +x);
		}
		if (f.remote_dns) ob.settings.remoteDNS = csv(f.remote_dns);
	}
	return { outbound: ob };
}

function summary(f) {
	let p = f.protocol;
	if (p == 'hysteria') return 'QUIC, TLS';
	if (p == 'wireguard') return 'UDP';
	if (p == 'masque') return index(f.alpn ?? '', 'h2') >= 0 && index(f.alpn, 'h3') < 0 ? 'HTTP/2, TLS' : 'HTTP/3, TLS';
	let r = [TN[f.network || 'raw']];
	if (SN[f.security]) push(r, SN[f.security]);
	if (index(f.flow ?? '', 'vision') >= 0) push(r, 'Vision');
	return join(', ', r);
}

function userpass(ui) {
	let i = index(ui, ':');
	if (i < 0) {
		let d = unb64(ui);
		if (d != null && index(d, ':') >= 0) { i = index(d, ':'); return [substr(d, 0, i), substr(d, i + 1)]; }
		return [unpct(ui), ''];
	}
	return [unpct(substr(ui, 0, i)), unpct(substr(ui, i + 1))];
}

// vmess:// is base64 of the v2rayN JSON; the extras (pcs, ech, mtu, extra) are ours
const VM = [['host', 'host'], ['sni', 'sni'], ['alpn', 'alpn'], ['fp', 'fp'], ['pin', 'pcs'], ['ech', 'ech'], ['kcp_mtu', 'mtu'], ['extra', 'extra']];

function vmess_fields(body) {
	let d = unb64(body), j;
	if (d == null) return { error: 'bad link' };
	try { j = json(d); } catch (e) { return { error: 'bad link' }; }
	if (type(j) != 'object') return { error: 'bad link' };
	let n = NET[j.net || 'tcp'];
	if (!n) return { error: 'unsupported transport' };
	let f = { protocol: 'vmess', address: j.add, port: +j.port, id: j.id, vmess_security: j.scy || 'auto', network: n, security: j.tls == 'tls' ? 'tls' : 'none' };
	set(f, n == 'xhttp' ? 'mode' : n == 'grpc' ? 'grpc_mode' : 'header', j.type);
	set(f, n == 'grpc' ? 'service_name' : n == 'kcp' ? 'seed' : 'path', j.path);
	for (let kv in VM) set(f, kv[0], j[kv[1]]);
	f.name = j.ps || f.address;
	return { fields: f };
}

// link -> { fields } or { error }; fields are not checked here
function fields_of(link) {
	let m = match(trim(link), /^([A-Za-z0-9]+):\/\/([^#]*)(#(.*))?$/);
	let sch = lc(m?.[1]), proto = SCHEMES[sch];
	if (!proto) return { error: 'unsupported link' };
	if (proto == 'vmess') {
		let r = vmess_fields(m[2]);
		if (m[4] && r.fields) r.fields.name = unpct(m[4]);
		return r;
	}
	let rest = m[2], qs = '', qi = index(rest, '?');
	if (qi >= 0) { qs = substr(rest, qi + 1); rest = substr(rest, 0, qi); }
	// the legacy ss:// form is base64 of the whole method:password@host:port
	if (proto == 'shadowsocks' && index(rest, '@') < 0) rest = unb64(rest) ?? rest;
	let h = match(rest, /^((.*)@)?(\[[^\]]+\]|[^:\/@]+)(:([0-9][0-9,-]*))?\/?$/);
	if (!h) return { error: 'bad link' };
	let ui = h[2], addr = h[3], q = parse_query(qs), ps = h[5];
	if (substr(addr, 0, 1) == '[') addr = substr(addr, 1, length(addr) - 2);
	// hysteria2 URIs may omit the port (443) or list ports to hop over, e.g. 123,5000-6000
	if (ps == null && proto != 'hysteria') return { error: 'bad link' };
	if (ps != null && !match(ps, /^[0-9]+$/) && proto != 'hysteria') return { error: 'bad link' };
	let f = { protocol: proto, address: addr, port: ps == null ? 443 : +match(ps, /^[0-9]+/)[0] };
	if (ps != null && !match(ps, /^[0-9]+$/) && !q.mport) q.mport = ps;

	if (proto in STREAM) {
		f.network = NET[q.type || 'raw'];
		if (!f.network) return { error: 'unsupported transport' };
		f.security = q.security || (sch == 'https' ? 'tls' : 'none');
		fill(f, q, SQ);
		if (f.network == 'grpc') { set(f, 'grpc_mode', q.mode); delete f.mode; }
	}
	if (proto == 'vless') {
		f.id = unpct(ui ?? '');
		f.encryption = q.encryption || 'none';
	} else if (proto == 'trojan') f.password = unpct(ui ?? '');
	else if (proto == 'shadowsocks') {
		if (q.plugin) return { error: 'ss plugins are not supported' };
		let u = unpct(ui ?? '');
		if (index(u, ':') < 0) u = unb64(ui ?? '') ?? '';
		let i = index(u, ':');
		if (i < 1) return { error: 'bad shadowsocks credentials' };
		f.method = substr(u, 0, i);
		f.password = substr(u, i + 1);
		if (q.uot == '1') f.uot = '1';
	} else if (proto == 'socks' || proto == 'http') {
		let up = userpass(ui ?? '');
		set(f, 'user', up[0]);
		set(f, 'password', up[1]);
	} else if (proto == 'hysteria') {
		f.password = unpct(ui ?? '');
		f.security = 'tls';
		fill(f, q, HQ);
	} else if (proto == 'wireguard') {
		f.secret_key = unpct(ui ?? '');
		fill(f, q, WQ);
	} else {
		// shortcut: no standard masque link exists, so this is our own form; upgrade if one appears
		f.security = 'tls';
		fill(f, q, MQ);
		if (q.headers) set(f, 'masque_headers', unb64(q.headers));
	}
	f.name = m[4] ? unpct(m[4]) : addr;
	return { fields: f };
}

function parse(link) {
	let r = fields_of(link);
	if (r.error) return r;
	let f = r.fields, o = outbound(f);
	if (o.error) return o;
	return { name: f.name, protocol: f.protocol, address: f.address, port: f.port, outbound: o.outbound, fields: f, summary: summary(f) };
}

function build(f) {
	if (type(f) != 'object') return { error: 'no fields' };
	let r = outbound(f);
	if (r.error) return r;
	let p = f.protocol, g = { ...f }, sch = p, ui = '', qs = '', extra = [];
	let hp = (index(f.address, ':') >= 0 ? `[${f.address}]` : f.address) + ':' + int(f.port);
	let frag = f.name ? '#' + pct(f.name) : '';

	if (p == 'vmess') {
		let n = f.network || 'raw', j = { v: '2', ps: f.name ?? '', add: f.address, port: '' + int(f.port), id: f.id, scy: f.vmess_security || 'auto',
			net: n == 'raw' ? 'tcp' : n, type: (n == 'xhttp' ? f.mode : n == 'grpc' ? f.grpc_mode : f.header) ?? '',
			path: (n == 'grpc' ? f.service_name : n == 'kcp' ? f.seed : f.path) ?? '', tls: f.security == 'tls' ? 'tls' : '' };
		for (let kv in VM) set(j, kv[1], f[kv[0]]);
		return { link: 'vmess://' + b64enc(sprintf('%J', j)) };
	}
	if (p in STREAM) {
		g.mode = f.network == 'grpc' ? f.grpc_mode : f.mode;
		if (p == 'http') { sch = f.security == 'tls' ? 'https' : 'http'; g.security = null; }
		qs = query(g, [['network', 'type'], ['security', 'security'], ...SQ]);
	}
	if (p == 'vless') ui = pct(f.id);
	else if (p == 'trojan') ui = pct(f.password);
	else if (p == 'shadowsocks') {
		sch = 'ss';
		// SIP002: 2022 methods keep a plain method:password, the others base64 it
		ui = match(f.method, /^2022-/) ? pct(f.method) + ':' + pct(f.password) : b64url(f.method + ':' + f.password);
		if (f.uot == '1') push(extra, 'uot=1');
	} else if (p == 'socks' || p == 'http') {
		if (p == 'socks') sch = 'socks5';
		if (f.user) ui = pct(f.user) + ':' + pct(f.password ?? '');
	} else if (p == 'hysteria') {
		sch = 'hysteria2';
		ui = pct(f.password);
		qs = query(g, HQ);
	} else if (p == 'wireguard') {
		ui = pct(f.secret_key);
		qs = query(g, WQ);
	} else {
		qs = query(g, MQ);
		if (f.masque_headers) push(extra, 'headers=' + pct(b64enc(f.masque_headers)));
	}
	qs = join('&', filter([qs, ...extra], length));
	return { link: `${sch}://${ui != '' ? ui + '@' : ''}${hp}${qs != '' ? '?' + qs : ''}${frag}` };
}

function parse_subscription(body) {
	body = trim(body);
	if (index(body, '://') < 0) body = unb64(replace(body, /\s+/g, '')) ?? body;
	let links = [];
	for (let l in split(body, /[\r\n]+/)) {
		l = trim(l);
		if (l != '') push(links, l);
	}
	return { links: links };
}

export { parse, build, parse_subscription };
