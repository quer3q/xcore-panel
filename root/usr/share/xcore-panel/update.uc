// Updaters. Usage: ucode -L /usr/share/xcore-panel/lib update.uc sub [<section>] | geo | xray check | xray install <tag>
import * as fs from 'fs';
import * as uci from 'uci';
import { parse, parse_subscription } from 'links';
import { merge } from 'subs';
import { load } from 'config';
import { XRAY, q, run, mkdirp, save, xray_version, newer, lock } from 'sys';

const RUN = '/var/run/xcore-panel', ETC = '/var/etc/xcore-panel', CONF = ETC + '/config.json';
const GEO = '/usr/share/xcore-panel/geo', INIT = '/etc/init.d/xcore-panel';
let c = uci.cursor(getenv('XCORE_PANEL_CONFDIR') || null);

function log(m) { system(['logger', '-t', 'xcore-panel', m]); }
function lastline(s) { let l = split(s, '\n'); return l[length(l) - 1]; }
function gen(k) { return load().g[k]; }
function service(cmd) { if (fs.stat(INIT)) system([INIT, cmd]); }

// XCORE_PANEL_FETCH_DIR: tests serve files from a local dir instead of the network.
function dl(url, dest, ua) {
	let d = getenv('XCORE_PANEL_FETCH_DIR');
	if (d) return system(['cp', d + '/' + replace(split(url, '?')[0], /^.*\//, ''), dest]) == 0;
	// curl, not uclient-fetch: uclient-fetch times out on github.com release redirects on some routers
	return system(`curl -fsSL --connect-timeout 15 --retry 2 -m 600 -o ${q(dest)} -A ${q(ua || 'xcore-panel')} ${q(url)}`) == 0;
}
function sha(f) { return match(run('sha256sum ' + q(f)).out, /^[0-9a-f]{64}/)?.[0]; }
// Writes src next to dest as dest.new, then renames it: a failure leaves dest untouched.
function install(src, dest, mode) {
	// sync before the rename: a power cut must not leave a truncated file
	if (system(['cp', src, dest + '.new']) != 0 || system(['chmod', mode, dest + '.new']) != 0 || system(['sync']) != 0 || system(['mv', dest + '.new', dest]) != 0) {
		system(['rm', '-f', dest + '.new']);
		die('install failed: ' + dest);
	}
}
// Tests a config (default: the running one) with the given binary and asset dir.
// Returns null when ok or when there is no config, else an error string.
function cfgtest(bin, assets, conf) {
	conf ??= CONF;
	if (!fs.stat(conf)) return null;
	let r = run(`XRAY_LOCATION_ASSET=${q(assets)} ${q(bin)} run -test -c ${q(conf)}`);
	return r.ok ? null : 'config test failed: ' + lastline(r.out);
}

function sub(tmp) {
	let want = ARGV[1], list = [];
	c.foreach('xcore-panel', 'subscription', s => { if (s['.name'] == want || (!want && s.enabled != '0')) push(list, s); });
	if (!length(list)) die('no subscription');
	let changed = false, errs = [], total = 0;
	let conf = (getenv('XCORE_PANEL_CONFDIR') || '/etc/config') + '/xcore-panel';
	// shortcut: a LuCI save during this update is lost if the check fails and the backup is restored; stage the changes if that ever matters
	if (system(['cp', conf, tmp + '/conf.bak']) != 0) die('cannot back up ' + conf);
	for (let s in list) {
		let res, f = tmp + '/sub';
		if (!dl(s.url, f, s.user_agent)) res = { error: 'fetch failed' };
		else {
			let nodes = [], skipped = 0;
			for (let l in parse_subscription(fs.readfile(f) ?? '').links) {
				let r = parse(l);
				if (r.error) skipped++;
				else push(nodes, { name: r.name, link: l });
			}
			res = { nodes: nodes, skipped: skipped, error: length(nodes) ? null : 'no supported nodes' };
		}
		if (merge(c, s['.name'], res)) changed = true;
		if (res.error) push(errs, `${s.name}: ${res.error}`);
		else total += length(res.nodes);
		log(`sub ${s.name}: ${res.error || length(res.nodes) + ' nodes, ' + res.skipped + ' skipped'}`);
	}
	c.save('xcore-panel');
	c.commit('xcore-panel');
	// a link can parse yet fail xray's own check; keep the old nodes rather than a config that cannot start
	if (changed) {
		let g = run(`ucode -L /usr/share/xcore-panel/lib /usr/share/xcore-panel/gen.uc -o ${q(tmp + '/gen')}`);
		let e = g.ok ? cfgtest(XRAY, GEO, tmp + '/gen/config.json') : 'config build failed: ' + lastline(g.out);
		if (e) {
			install(tmp + '/conf.bak', conf, '600');
			die(`kept the old nodes, the new ones fail the check: ${e}`);
		}
		service('reload');
	}
	if (length(errs)) die(join('; ', errs));
	return `${total} nodes`;
}

function geo(tmp) {
	let names = ['geoip', 'geosite'];
	fs.mkdir(tmp + '/a');
	for (let n in names) {
		let f = tmp + `/a/${n}.dat`, u = gen(n + '_url');
		if (!u) die(`no ${n}_url`);
		if (!dl(u, f) || !dl(u + '.sha256sum', f + '.sum')) die(`${n}: download failed`);
		let want = match(lc(fs.readfile(f + '.sum') ?? ''), /[0-9a-f]{64}/)?.[0];
		if (!want || sha(f) != want) die(`${n}: checksum mismatch`);
	}
	let e = cfgtest(XRAY, tmp + '/a');
	if (e) die(e);
	for (let n in names) install(tmp + `/a/${n}.dat`, `${GEO}/${n}.dat`, '644');
	system(`rm -f ${ETC}/*.codes`);
	service('restart');
	return 'geodata updated';
}

function xray_check(tmp) {
	if (!dl('https://api.github.com/repos/XTLS/Xray-core/releases?per_page=10', tmp + '/rel')) die('fetch failed');
	let rels = json(fs.readfile(tmp + '/rel') ?? '');
	for (let r in (type(rels) == 'array' ? rels : []))
		if (!r.draft && (!r.prerelease || gen('xray_prerelease') == '1')) {
			mkdirp(ETC);
			save(ETC + '/xray-latest.json', sprintf('%J\n', { tag: r.tag_name, published: r.published_at }));
			return r.tag_name;
		}
	die('no release found');
}

function xray_install(tmp, tag) {
	let arch = trim(fs.readfile('/usr/share/xcore-panel/xray-asset') ?? '');
	if (!match(tag, /^v?[0-9A-Za-z._-]+$/)) die('bad tag');
	if (!arch) die('unsupported arch');
	let member = index(arch, 'mips') == 0 ? 'xray_softfloat' : 'xray'; // same pick as build.sh
	let asset = `Xray-linux-${arch}.zip`, z = tmp + '/' + asset;
	let u = `https://github.com/XTLS/Xray-core/releases/download/${tag}/${asset}`;
	if (!dl(u, z) || !dl(u + '.dgst', z + '.dgst')) die('download failed');
	let want = match(fs.readfile(z + '.dgst') ?? '', /SHA2-256= *([0-9a-fA-F]{64})/)?.[1];
	if (!want || sha(z) != lc(want)) die('checksum mismatch');
	fs.mkdir(tmp + '/x');
	let r = run(`unzip -o ${q(z)} ${member} -d ${q(tmp + '/x')}`);
	if (!r.ok) die('unzip failed: ' + lastline(r.out));
	let bin = tmp + '/x/' + member;
	r = run(q(bin) + ' version');
	if (!r.ok) die('xray version failed: ' + lastline(r.out));
	let e = cfgtest(bin, GEO);
	if (e) die(e);
	install(bin, XRAY, '755');
	service('restart');
	return `installed ${tag}`;
}

// Installs only a newer release; an equal or older tag downloads nothing.
function xray_auto(tmp) {
	let latest = xray_check(tmp);
	if (!newer(latest, xray_version())) return 'xray is current';
	return xray_install(tmp, latest);
}

const USAGE = 'usage: update.uc sub [<section>] | geo | xray check|install <tag>|auto\n';
const fns = {
	sub: (tmp) => sub(tmp),
	geo: (tmp) => geo(tmp),
	xray: (tmp) => ARGV[1] == 'check' ? xray_check(tmp) : ARGV[1] == 'install' ? xray_install(tmp, ARGV[2]) : ARGV[1] == 'auto' ? xray_auto(tmp) : die(USAGE)
};
const what = join(' ', ARGV);
if (!fns[ARGV[0]]) { warn(USAGE); exit(1); }

mkdirp(RUN);
if (!lock(RUN + '/job.lock')) { warn('another job is running\n'); exit(1); }
system('rm -rf /tmp/xcore-panel-upd.*'); // leftovers of a killed job
let tmp = trim(run('mktemp -d /tmp/xcore-panel-upd.XXXXXX').out);
let job = { what: what, state: 'running', msg: '', started: time(), finished: null };
save(RUN + '/job.json', sprintf('%J\n', job));
log('start ' + what);
let msg;
try { msg = fns[ARGV[0]](tmp); job.state = 'ok'; }
catch (e) { msg = e.message; job.state = 'error'; }
job.msg = msg;
job.finished = time();
save(RUN + '/job.json', sprintf('%J\n', job));
log(`${what}: ${job.state}: ${msg}`);
system(['rm', '-rf', tmp]);
fs.unlink(RUN + '/job.lock');
exit(job.state == 'ok' ? 0 : 1);
