import { lookup, parse_query, geosite, geoip } from 'lookup';
import { writefile, stat, popen } from 'fs';

function eq(a, b, msg) { if (sprintf('%J', a) != sprintf('%J', b)) { warn(`FAIL ${msg}: ${sprintf('%J', a)} != ${sprintf('%J', b)}\n`); exit(1); } }
function ld(tag, body) { return chr(tag, length(body)) + body; }

// Fixture .dat files in protobuf wire format.
let dom = (ty, v, ...attrs) => ld(0x12, (ty ? chr(0x08, ty) : '') + ld(0x12, v) + join('', map(attrs, (a) => ld(0x1a, ld(0x0a, a) + chr(0x10, 1)))));
let site = (code, ...d) => ld(0x0a, ld(0x0a, code) + join('', d));
writefile('/tmp/l-geosite.dat',
	site('EXAMPLE', dom(2, 'example.com', 'cn'), dom(3, 'www.example.org'), dom(0, 'tracker'), dom(1, '^ads[0-9]+\\.example\\.net$')) +
	site('OTHER', dom(2, 'example.com')));
let v6 = chr(0x20, 0x01, 0x0d, 0xb8) + '\0\0\0\0\0\0\0\0\0\0\0\0';
let cidr = (ip, p) => ld(0x12, ld(0x0a, ip) + chr(0x10, p));
writefile('/tmp/l-geoip.dat',
	site('TEST', cidr(chr(192, 0, 2, 0), 24), cidr(v6, 32)) +
	site('REV', cidr(chr(198, 51, 100, 0), 24), "\x18\x01"));
let o = { geosite: '/tmp/l-geosite.dat', geoip: '/tmp/l-geoip.dat', cache: '/tmp/l-cache' };

// Config through the real loader, so rules arrive as the generator sees them.
let p = popen(`XCORE_PANEL_CONFDIR=/w/tests/fixtures/lookup ucode -L /w/root/usr/share/xcore-panel/lib -e "import { load } from 'config'; print(sprintf('%J', load()))"`);
let cfg = json(p.read('all')); p.close();
let go = (q) => lookup(q, cfg, o);
let names = (r) => join(',', map(r.rules.matches, (m) => m.rule));

// input validation
for (let bad in [ '', 'a b', 'exa;mple.com', '999.1.1.1', 'a..b', '-a.com', 'é.com', '1:2:3', replace(sprintf('%300s', ''), ' ', 'a') ])
	eq(parse_query(bad).error != null, true, `rejects '${substr(bad, 0, 12)}'`);
eq(parse_query(' WWW.Example.com. ').name, 'www.example.com', 'normalised');
eq(parse_query('2001:DB8::1').kind, 'ip', 'v6 kind');

// domain: root domain with attribute, parent suffix, full, keyword, regexp
let r = go('example.com');
eq(map(r.geo, (h) => `${h.code}:${h.type}:${h.value}:${join('+', h.attrs)}`), [ 'example:domain:example.com:cn', 'other:domain:example.com:' ], 'root hits');
eq(r.rules.applied.rule, 'r3', 'first match wins');
eq(r.rules.applied.line, 'geosite:example@cn', 'matching line');
eq(r.rules.applied.target_name, 'Node 1', 'target name');
eq(names(r), 'r1,r3,r5', 'disabled rule skipped, dependent rules listed');
eq([ r.rules.matches[0].depends, r.rules.matches[2].depends ], [ 'protocol', 'network udp' ], 'depends');
eq(r.rules.skipped_ip, 2, 'ip lines need DNS');
eq(map(go('a.b.example.com').geo, (h) => h.code), [ 'example', 'other' ], 'parent suffix');
eq(go('www.example.org').rules.applied.line, 'full:www.example.org', 'full line');
eq(map(go('www.example.org').geo, (h) => h.type), [ 'full' ], 'full hit');
eq(go('example.org').geo, [], 'full is exact');
r = go('my-tracker.test');
eq([ r.geo[0].type, r.geo[0].value, r.rules.applied.line, r.rules.applied.target_name ], [ 'keyword', 'tracker', 'tracker', 'Fast' ], 'keyword');
eq(go('ads12.example.net').geo[0].type, 'regexp', 'regexp');
eq(go('nothing.test').rules.applied, null, 'no rule');
eq(go('nothing.test').rules.fallback, { target: 'node:n1', target_name: 'Node 1' }, 'fallback');

// IP: v4 CIDR, v6, reverse_match skipped
r = go('192.0.2.7');
eq(r.geo, [ { code: 'test', cidr: '192.0.2.0/24' } ], 'v4 hit');
eq([ r.rules.applied.rule, r.rules.applied.line ], [ 'r4', '192.0.2.0/24' ], 'v4 rule');
eq(go('2001:db8::1').geo, [ { code: 'test', cidr: '2001:db8::/32' } ], 'v6 hit');
eq(go('2001:db8::1').rules.applied.line, 'geoip:test', 'v6 geoip line');
eq(go('2001:db9::1').rules.applied, null, 'v6 no rule');
eq(go('198.51.100.5').geo, [], 'reverse_match not listed');
eq(go('203.0.113.1').rules.applied, null, 'v4 miss');

// real files
if (stat('tests/.cache/bundle/geosite.dat') && stat('tests/.cache/bundle/geoip.dat')) {
	let t = (f) => { let a = clock(true); let v = f(); let b = clock(true); return { v: v, ms: (b[0] - a[0]) * 1000 + (b[1] - a[1]) / 1e6 }; };
	let rg = 'tests/.cache/bundle/geosite.dat', ri = 'tests/.cache/bundle/geoip.dat';
	system('rm -rf /tmp/l-real');
	let s0 = t(() => geosite(rg, 'www.telegram.org', '/tmp/l-real'));
	let s1 = t(() => geosite(rg, 'www.telegram.org', '/tmp/l-real'));
	let i4 = t(() => geoip(ri, parse_query('149.154.167.99').ip));
	let i6 = t(() => geoip(ri, parse_query('2001:4860:4860::8888').ip));
	eq('telegram' in map(s1.v, (h) => h.code), true, 'real geosite telegram');
	eq('telegram' in map(i4.v, (h) => h.code), true, 'real geoip telegram');
	eq(length(i6.v) > 0, true, 'real geoip v6');
	print(sprintf('timings ms: domain+cache build %.0f, domain %.0f, ipv4 %.0f, ipv6 %.0f\n', s0.ms, s1.ms, i4.ms, i6.ms));
}
print('lookup ok\n');
