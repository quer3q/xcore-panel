import { readfile, writefile, rename, mkdir, stat } from 'fs';

// Looks a domain or IP up in our routing rules and in geosite.dat / geoip.dat.
// The .dat files are read whole and searched with index() for the exact protobuf bytes of the
// query, so a lookup never decodes the ~500k entries. Only keyword and regexp entries
// are listed once (cached by file size and mtime), because they cannot be searched by value.

const TYPES = [ 'keyword', 'regexp', 'domain', 'full' ];
let pos, memo = {}; // pos: read offset set by varint()

function varint(b, p) {
	let v = 0, m = 1, c = 0x80;
	while (c >= 0x80) {
		c = ord(b, p++);
		v += (c & 0x7f) * m;
		m *= 128;
	}
	pos = p;
	return v;
}

// Length prefix; lengths stay below 16384.
function lenb(n) { return n < 128 ? chr(n) : chr(0x80 | (n & 0x7f), n >> 7); }

// Top-level entries: start offsets, end offsets and lowercase country codes.
function table(b) {
	let t = { s: [], e: [], c: [] }, p = 0, L = length(b);
	while (p < L && ord(b, p) == 0x0a) {
		let n = varint(b, p + 1), s = pos;
		push(t.s, s);
		push(t.e, s + n);
		push(t.c, ord(b, s) == 0x0a ? lc(substr(b, s + 2, ord(b, s + 1))) : '');
		p = s + n;
	}
	return t;
}

function entry_of(t, off) {
	let lo = 0, hi = length(t.s) - 1;
	while (lo < hi) {
		let mid = (lo + hi + 1) >> 1;
		if (t.s[mid] <= off) lo = mid; else hi = mid - 1;
	}
	return lo;
}

// Offsets of every occurrence of pat. split() copies the file, so it only runs on a hit.
function hits(b, pat) {
	if (index(b, pat) < 0) return [];
	let parts = split(b, pat), off = 0, r = [];
	for (let i = 0; i < length(parts) - 1; i++) {
		off += length(parts[i]);
		push(r, off);
		off += length(pat);
	}
	return r;
}

// Domain message that starts at p: type, value, attribute keys.
function dom_at(b, p) {
	let ty = 0;
	if (ord(b, p) == 0x08) { ty = ord(b, p + 1); p += 2; }
	if (ord(b, p) != 0x12) return null;
	let n = varint(b, p + 1), d = { type: TYPES[ty], value: substr(b, pos, n), attrs: [] };
	p = pos + n;
	while (ord(b, p) == 0x1a) {
		let al = varint(b, p + 1), q = pos;
		push(d.attrs, substr(b, q + 2, ord(b, q + 1)));
		p = q + al;
	}
	return d;
}

// shortcut: plain keywords with attributes or longer than 60 bytes are not listed; the bundled
// files have none. Upgrade by walking every entry once if a source ever ships them.
function build_list(b, t) {
	let r = [], add = (off) => {
		let d = dom_at(b, off);
		if (d) push(r, { t: d.type, v: d.value, c: t.c[entry_of(t, off)], a: d.attrs });
	};
	for (let off in hits(b, "\x08\x01\x12")) add(off);
	for (let n = 1; n <= 60; n++)
		for (let off in hits(b, chr(0x12, n + 2, 0x12, n))) add(off + 2);
	return r;
}

function kwlist(path, b, t, cachedir) {
	let st = stat(path), key = `${st.size}:${st.mtime}`, file = `${cachedir}/lookup-geosite.json`;
	if (memo[path]?.key == key) return memo[path].list;
	let c = json(readfile(file) ?? 'null'), list;
	if (c?.key == key && c.path == path) list = c.list;
	else {
		list = build_list(b, t);
		mkdir(cachedir);
		// a failed write only costs a rebuild next time
		if (writefile(file + '.new', sprintf('%J', { key: key, path: path, list: list }))) rename(file + '.new', file);
	}
	memo[path] = { key: key, list: list };
	return list;
}

// Categories of geosite.dat that contain the domain: [{code, type, value, attrs}], or null without the file.
function geosite(path, name, cachedir) {
	let b = readfile(path);
	if (b == null) return null;
	let t = table(b), r = [], seen = {};
	let add = (code, d) => {
		let k = `${code} ${d.type} ${d.value}`;
		if (!seen[k]) { seen[k] = true; push(r, { code: code, type: d.type, value: d.value, attrs: d.attrs }); }
	};
	let pats = [ [ "\x08\x03\x12", name ] ], labels = split(name, '.');
	for (let i = 0; i < length(labels); i++) push(pats, [ "\x08\x02\x12", join('.', slice(labels, i)) ]);
	for (let x in pats) {
		for (let off in hits(b, x[0] + lenb(length(x[1])) + x[1])) {
			let d = dom_at(b, off);
			if (d?.value == x[1]) add(t.c[entry_of(t, off)], d);
		}
	}
	for (let k in kwlist(path, b, t, cachedir)) {
		let ok = k.t == 'keyword' ? index(name, k.v) >= 0 : false;
		if (k.t == 'regexp') try { ok = !!match(name, regexp(k.v)); } catch (e) { } // RE2-only syntax is skipped
		if (ok) add(k.c, { type: k.t, value: k.v, attrs: k.a });
	}
	return sort(r, (a, b) => a.code < b.code ? -1 : a.code > b.code ? 1 : 0);
}

// First `p` bits of ip (a byte string), the rest zero.
function netaddr(ip, p) {
	let r = '';
	for (let i = 0; i < length(ip); i++) {
		let k = p - i * 8;
		r += chr(k >= 8 ? ord(ip, i) : k <= 0 ? 0 : ord(ip, i) & (0xff << (8 - k)) & 0xff);
	}
	return r;
}

function fmtip(ip) {
	if (length(ip) == 4) return join('.', map([ 0, 1, 2, 3 ], (i) => ord(ip, i)));
	let g = map([ 0, 2, 4, 6, 8, 10, 12, 14 ], (i) => ord(ip, i) * 256 + ord(ip, i + 1)), best = 0, at = -1, run = 0;
	for (let i = 0; i < 8; i++) {
		run = g[i] == 0 ? run + 1 : 0;
		if (run > best && run > 1) { best = run; at = i - run + 1; }
	}
	let h = (a) => join(':', map(a, (x) => sprintf('%x', x)));
	return at < 0 ? h(g) : h(slice(g, 0, at)) + '::' + h(slice(g, at + best));
}

// geoip.dat codes whose CIDR list contains the IP: [{code, cidr}], or null without the file.
// shortcut: 0.0.0.0/0 is not searched (proto3 omits prefix 0), nobody asks for it.
function geoip(path, ip) {
	let b = readfile(path);
	if (b == null) return null;
	let t = table(b), r = [];
	for (let p = 1; p <= length(ip) * 8; p++) {
		let net = netaddr(ip, p);
		for (let off in hits(b, chr(0x0a, length(net)) + net + chr(0x10) + lenb(p))) {
			let i = entry_of(t, off);
			// reverse_match (field 3, last in the entry) means "everything but these"
			if (substr(b, t.e[i] - 2, 2) != "\x18\x01") push(r, { code: t.c[i], cidr: fmtip(net) + '/' + p });
		}
	}
	return r;
}

// IPv4 or IPv6 text to a byte string, or null.
function parse_ip(s) {
	let m = match(s, /^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)$/);
	if (m) return +m[1] > 255 || +m[2] > 255 || +m[3] > 255 || +m[4] > 255 ? null : chr(+m[1], +m[2], +m[3], +m[4]);
	if (!match(s, /^[0-9a-f:]+$/) || index(s, ':') < 0) return null;
	let h = split(s, '::'), a = h[0] == '' ? [] : split(h[0], ':'), z = [];
	if (length(h) > 2) return null;
	if (length(h) == 2) {
		z = h[1] == '' ? [] : split(h[1], ':');
		if (length(a) + length(z) > 7) return null;
		while (length(a) + length(z) < 8) push(a, '0');
	}
	if (length(h) == 1 && length(a) != 8) return null;
	let r = '';
	for (let g in [ ...a, ...z ]) {
		if (!match(g, /^[0-9a-f]{1,4}$/)) return null;
		r += chr(hex(g) >> 8, hex(g) & 255);
	}
	return r;
}

// Validates the user's text. Returns {kind: 'ip'|'domain', name, ip} or {error}.
function parse_query(q) {
	q = lc(trim(type(q) == 'string' ? q : ''));
	if (substr(q, -1) == '.') q = substr(q, 0, -1);
	if (q == '') return { error: 'Enter a domain or an IP address.' };
	if (length(q) > 253) return { error: 'The name is too long.' };
	let ip = parse_ip(q);
	if (ip) return { kind: 'ip', name: fmtip(ip), ip: ip };
	// IDNs must come as punycode, as in the rules
	if (match(q, /^[0-9.]+$/) || !match(q, /^[a-z0-9_]([a-z0-9_.-]*[a-z0-9_])?$/) || index(q, '..') >= 0)
		return { error: 'Not a valid domain name or IP address.' };
	return { kind: 'domain', name: q };
}

// Rule-line semantics of lib/xray.uc: a line that is no ip, protocol or known prefix is a substring match.
function line_match(l, q, geo) {
	let i = index(l, ':'), k = i < 0 ? '' : substr(l, 0, i), v = i < 0 ? l : substr(l, i + 1);
	if (k == 'protocol') return 'protocol';
	let isip = k == 'geoip' || !!match(l, /^[0-9.:]+(\/[0-9]+)?$/);
	if (isip != (q.kind == 'ip')) return isip ? 'skip-ip' : null;
	if (k == 'geoip') {
		let neg = index(v, '!') == 0, code = lc(replace(v, /^!/, ''));
		let h = filter(geo.geoip ?? [], (x) => x.code == code)[0];
		return geo.geoip && (!!h != neg) ? { geoip: h } : null;
	}
	if (isip) {
		let c = split(l, '/'), net = parse_ip(c[0]), p = c[1] == null ? length(net) * 8 : +c[1];
		return net && length(net) == length(q.ip) && p <= length(net) * 8 && netaddr(q.ip, p) == netaddr(net, p) ? {} : null;
	}
	if (k == 'geosite') {
		let code = lc(replace(v, /@.*/, '')), at = match(v, /@(.+)$/)?.[1];
		let h = filter(geo.geosite ?? [], (x) => x.code == code && (!at || (index(at, '!') == 0 ? !(substr(at, 1) in x.attrs) : at in x.attrs)))[0];
		return h ? { geosite: h } : null;
	}
	let n = q.name;
	if (k == 'domain') return n == v || substr(n, -length(v) - 1) == '.' + v ? {} : null;
	if (k == 'full') return n == v ? {} : null;
	if (k == 'regexp') { try { return match(n, regexp(v)) ? {} : null; } catch (e) { return null; } }
	if (k == 'keyword') return index(n, v) >= 0 ? {} : null;
	if (k == 'ext') return null; // shortcut: external files are not read, add if rules use them
	return index(n, l) >= 0 ? {} : null; // no prefix: substring, like xray
}

// Walks the enabled rules in order. A protocol line or a non-default network only may match.
function resolve(cfg, q, geo) {
	let tname = (t) => (match(t, /^(node|balancer):(.+)$/) ? ((substr(t, 0, 1) == 'n' ? cfg.nodes : cfg.bals)[replace(t, /^[a-z]+:/, '')]?.name) : null);
	let ref = (t) => ({ target: t, target_name: tname(t) });
	let r = { applied: null, matches: [], fallback: ref(cfg.g.default_target), skipped_ip: 0 };
	for (let rule in cfg.rules) {
		if (!rule.enabled) continue;
		for (let l in rule.match) {
			l = trim(l);
			let m = line_match(l, q, geo);
			if (m == 'skip-ip') { r.skipped_ip++; continue; }
			if (!m) continue;
			let e = { rule: rule.id, name: rule.name, ...ref(rule.target), line: l };
			if (m == 'protocol') e.depends = 'protocol';
			else if (rule.network != 'tcp,udp') e.depends = 'network ' + rule.network;
			if (type(m) == 'object' && (m.geosite || m.geoip)) e.via = m.geosite ?? m.geoip;
			push(r.matches, e);
			if (!e.depends && !r.applied) r.applied = e;
		}
	}
	return r;
}

// o: {geosite, geoip (paths), cache (dir)}. Returns {ok, kind, name, rules, geo} or {ok: false, error}.
function lookup(query, cfg, o) {
	let q = parse_query(query);
	if (q.error) return { ok: false, error: q.error };
	let geo = q.kind == 'ip' ? { geoip: geoip(o.geoip, q.ip) } : { geosite: geosite(o.geosite, q.name, o.cache) };
	return { ok: true, kind: q.kind, name: q.name, rules: resolve(cfg, q, geo), geo: geo[q.kind == 'ip' ? 'geoip' : 'geosite'] ?? false };
}

export { lookup, parse_query, resolve, geosite, geoip, netaddr, fmtip };
