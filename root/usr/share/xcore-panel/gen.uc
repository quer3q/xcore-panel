import { load } from 'config';
import { mkdirp, save } from 'sys';
import { check, check_match } from 'check';
import { build as xray } from 'xray';
import { build as nft, acl_src } from 'nft';
import { readfile } from 'fs';

// gen.uc [-o dir]            writes config.json, xcore-panel.nft, killswitch.nft and problems.json, prints problems as JSON lines
// gen.uc [-o dir] check <m>...  prints [{match, error}]

let out = '/var/etc/xcore-panel', ms = [], mode;
for (let i = 0; i < length(ARGV); i++) {
	if (ARGV[i] == '-o') out = ARGV[++i];
	else if (ARGV[i] == 'check' && !mode) mode = 'check';
	else push(ms, ARGV[i]);
}
let cfg = load();

if (mode == 'check') {
	print(sprintf('%J', map(ms, (m) => ({ match: m, error: check_match(m, cfg.g, out) }))), '\n');
	exit(0);
}

let problems = check(cfg, out);
let conf = xray(cfg, problems), rules = nft(cfg, problems);
let bad = false;
for (let p in problems) {
	print(sprintf('%J', p), '\n');
	if (p.level == 'error') bad = true;
}
mkdirp(out);
save(out + '/problems.json', sprintf('%J\n', problems));
if (bad) exit(1);
save(out + '/config.json', sprintf('%J', conf));
save(out + '/xcore-panel.nft', rules);
// killswitch table with bypass ACL devices exempt; @LAN@ is filled in by the init script
// in ACL order, so a device an earlier non-bypass ACL owns stays blocked
let ex = { forward: '', input: '' }, byp = length(filter(cfg.acls, (a) => a.enabled && a.target == 'bypass'));
for (let a in (byp ? cfg.acls : []))
	if (a.enabled)
		for (let m in acl_src(a)) {
			let s = `		iifname "@LAN@" ${m} `;
			ex.forward += s + (a.target == 'bypass' ? 'return' : 'oifname != "@LAN@" drop') + '\n';
			ex.input += s + (a.target == 'bypass' ? 'return' : 'meta l4proto { tcp, udp } th dport 53 reject') + '\n';
		}
save(out + '/killswitch.nft', replace(readfile(sourcepath(0, true) + '/killswitch.nft'), /(		type filter hook (forward|input)[^\n]*\n)/g, (l, h, c) => h + ex[c]));
