import { popen, open, readfile, writefile, rename, unlink, stat } from 'fs';

// Shared helpers for the updater, the generator and the rpcd plugin.

const XRAY = '/usr/share/xcore-panel/bin/xray';

function q(s) { return "'" + replace('' + s, "'", "'\\''") + "'"; }

function run(cmd) {
	let p = popen(cmd + ' 2>&1');
	let out = p ? p.read('all') : '';
	return { ok: p ? p.close() == 0 : false, out: trim(out) };
}

function mkdirp(d) { system(['mkdir', '-p', d]); }

// Writes next to the file and renames, so readers never see half a file.
function save(f, s) {
	if (!writefile(f + '.new', s) || !rename(f + '.new', f)) die('write failed: ' + f);
}

function xray_version(bin) { return match(run(q(bin ?? XRAY) + ' version').out, /^Xray (\S+)/)?.[1]; }

// Dotted-number compare: true when a is newer than b ("v" prefix ignored).
// shortcut: a suffix like -rc1 counts as 0, upgrade if pre-release tags must order.
function newer(a, b) {
	let x = split(ltrim(a, 'v'), '.'), y = split(ltrim(b ?? '', 'v'), '.');
	let n = length(x) > length(y) ? length(x) : length(y);
	for (let i = 0; i < n; i++) {
		let m = +x[i] || 0, k = +y[i] || 0;
		if (m != k) return m > k;
	}
	return false;
}

// Job lock file holds the owner pid; a lock whose pid is gone is stale and removed.
function busy(f) {
	let p = trim(readfile(f) ?? '');
	// shortcut: an empty file (owner between create and write) counts as stale, a tiny race.
	if (p != '' && stat('/proc/' + p)) return true;
	unlink(f);
	return false;
}

function lock(f) {
	if (busy(f)) return false;
	let h = open(f, 'wx');
	if (!h) return false;
	h.write(split(readfile('/proc/self/stat') ?? '', ' ')[0]);
	h.close();
	return true;
}

export { XRAY, q, run, mkdirp, save, xray_version, newer, busy, lock };
