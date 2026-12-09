import { load } from 'config';
import { mkdirp, save } from 'sys';
import { check, check_match } from 'check';
import { build as xray } from 'xray';
import { build as nft } from 'nft';

// gen.uc [-o dir]            writes config.json, xcore-panel.nft and problems.json, prints problems as JSON lines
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
