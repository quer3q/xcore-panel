import { codes } from 'geodat';
import { readfile, stat } from 'fs';
import { markval, needs_xray } from 'config';
import { mkdirp, save } from 'sys';

// Validates matches and rules. Problems are {level, rule, msg}.

let cache = {};

// Set of lowercase codes of geosite/geoip.dat; cached as <outdir>/<kind>.codes.
function codeset(kind, g, outdir) {
	let dat = `${g.asset_dir}/${kind}.dat`, file = `${outdir}/${kind}.codes`;
	let sd = stat(dat), sc = stat(file), list;
	if (!sd) return null;
	// the rpcd plugin lives long: a new geodata file invalidates the cache
	if (cache[kind]?.mtime == sd.mtime) return cache[kind].set;
	if (sc && sc.mtime >= sd.mtime) list = split(trim(readfile(file) ?? ''), '\n');
	else {
		list = codes(dat) || [];
		mkdirp(outdir);
		save(file, join('\n', list) + '\n');
	}
	let set = {};
	for (let c in list) set[c] = true;
	cache[kind] = { mtime: sd.mtime, set: set };
	return set;
}

function ipv4(s) {
	// no leading zeros: nft reads 010 as octal and 08 as a hostname
	let m = match(s, /^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\/(0|[1-9][0-9]*))?$/);
	if (!m) return false;
	for (let i = 1; i <= 4; i++) if (+m[i] > 255) return false;
	return m[6] == null || +m[6] <= 32;
}

function iple(a, b) {
	let n = (s) => { let v = 0; for (let y in split(s, '.')) v = v * 256 + +y; return v; };
	return n(a) <= n(b);
}

// Returns an error string, or null when the match is valid.
function check_match(m, g, outdir) {
	let i = index(m, ':'), k = i < 0 ? '' : substr(m, 0, i), v = i < 0 ? m : substr(m, i + 1);
	if (trim(m) == '' || substr(trim(m), 0, 1) == '#') return null; // comment or blank line
	if (k == 'geosite' || k == 'geoip') {
		let code = lc(replace(replace(v, /@.*/, ''), /^!/, ''));
		let set = codeset(k, g, outdir);
		if (!set) return `${k}.dat not found`;
		return set[code] ? null : `unknown ${k} code: ${code}`;
	}
	if (k == 'protocol') return v in ['bittorrent', 'http', 'tls', 'quic'] ? null : `unknown protocol: ${v}`;
	if (match(m, /^[0-9.]+(\/[0-9]+)?$/)) return ipv4(m) ? null : 'bad IPv4 address or CIDR';
	if (match(m, /^[0-9a-fA-F:]+(\/[0-9]+)?$/) && index(m, ':') >= 0) return 'IPv6 is not supported';
	if (k == 'regexp') {
		try { regexp(v); } catch (e) { return 'bad regexp'; }
	}
	if (k == 'ext') return match(v, /^[^:]+:[^:]+$/) ? null : 'ext needs file:tag';
	return v == '' ? 'empty value' : null;
}

function check(cfg, outdir) {
	let g = cfg.g, p = [], tm = markval(g.tproxy_mark);
	let add = (level, rule, msg) => push(p, { level: level, rule: rule, msg: msg });
	let target_ok = (t) => t in ['direct', 'block'] ||
		(match(t, /^node:(.+)$/) && cfg.nodes[substr(t, 5)]) || (match(t, /^balancer:(.+)$/) && cfg.bals[substr(t, 9)]);
	// 0 would route all unmarked traffic to tproxy; zapret2 owns 0x2c000000
	if (!tm || (tm & 0x2c000000)) add('error', 'general', `bad tproxy_mark: ${g.tproxy_mark}`);
	if (!target_ok(g.default_target)) add('error', 'general', `unknown default_target: ${g.default_target}`);
	// sources reach the nft file: only these shapes may pass
	let ip4 = (s) => match(s, /^[0-9.]+$/) && ipv4(s);
	let src_ok = (s) => match(s, /^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/) || ip4(s) ||
		(match(s, /^[0-9.]+\/[0-9]+$/) && ipv4(s)) ||
		(match(s, /^[0-9.]+-[0-9.]+$/) && ip4(split(s, '-')[0]) && ip4(split(s, '-')[1]) && iple(split(s, '-')[0], split(s, '-')[1]));
	for (let a in cfg.acls) {
		if (!a.enabled) continue;
		if (!(a.target in ['rules', 'bypass']) && !target_ok(a.target)) add('error', a.name, `unknown target: ${a.target}`);
		if (!length(a.source)) add('error', a.name, 'no devices');
		for (let x in a.source) if (!src_ok(x)) add('error', a.name, `bad source: ${x}`);
	}
	for (let r in cfg.rules) {
		if (!r.enabled) continue;
		if (!target_ok(r.target)) add('error', r.name, `unknown target: ${r.target}`);
		let m = markval(r.mark);
		if (m == null) add('error', r.name, `bad mark: ${r.mark}`);
		else if (tm && (m & tm)) add('error', r.name, `mark ${r.mark} overlaps tproxy_mark`);
		let xr = needs_xray(r.target, r.mark);
		for (let x in r.match) {
			let e = check_match(x, g, outdir);
			if (e) add('error', r.name, `${x}: ${e}`);
			else if (xr && g.mode != 'all' && index(x, 'geoip:!') == 0)
				add('error', r.name, `${x}: negated geoip cannot be used in rule mode`);
			if (index(x, 'protocol:') == 0 && g.mode != 'all')
				add('warn', r.name, `${x} works only in all mode`);
		}
	}
	return p;
}

export { check, check_match };
