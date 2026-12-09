'use strict';

import { stat, readfile } from 'fs';
import { connect } from 'ubus';
import { XRAY, run, xray_version, busy } from '/usr/share/xcore-panel/lib/sys.uc';
import { load } from '/usr/share/xcore-panel/lib/config.uc';
import { check_match } from '/usr/share/xcore-panel/lib/check.uc';
import { lookup } from '/usr/share/xcore-panel/lib/lookup.uc';
import { parse, build } from '/usr/share/xcore-panel/lib/links.uc';

const RUN = '/var/run/xcore-panel', ETC = '/var/etc/xcore-panel', SHARE = '/usr/share/xcore-panel';

let bus, xv = {}, zv = {};

function readjson(f) { return json(readfile(f) ?? 'null'); }
// Last update job; one that finished over a day ago is dropped.
function lastjob() { let j = readjson(RUN + '/job.json'); return j?.finished && time() - j.finished > 86400 ? null : j; }
function fileinfo(f) { let s = stat(f); return s ? { size: s.size, mtime: s.mtime } : null; }

function procinfo(pid) {
	if (!pid || !stat('/proc/' + pid)) return {};
	let rss = match(readfile(`/proc/${pid}/status`) ?? '', /VmRSS:\s+(\d+)/)?.[1];
	// shortcut: assumes 100 clock ticks per second, fix if a target differs.
	let st = split(replace(readfile(`/proc/${pid}/stat`) ?? '', /^.*\) /, ''), ' ')[19];
	let up = +split(readfile('/proc/uptime') ?? '', ' ')[0];
	return { pid: pid, rss_kb: rss ? +rss : null, uptime_s: st ? int(up - +st / 100) : null };
}

function pidinfo() {
	bus ??= connect();
	let r = bus?.call('service', 'list', { name: 'xcore-panel' });
	return procinfo(r?.["xcore-panel"]?.instances?.xray?.pid);
}

// Bytes through node and balancer outbounds since the core started; null when xray has no stats.
function traffic() {
	let r = run('curl -s -m 2 http://127.0.0.1:10812/debug/vars');
	let o = null;
	try { o = r.ok ? json(r.out)?.stats?.outbound : null; } catch (e) {}
	if (type(o) != 'object') return null;
	let up = 0, down = 0;
	for (let tag, c in o)
		if (!match(tag, /^(direct|block$|dns-out$)/)) { up += +(c.uplink ?? 0); down += +(c.downlink ?? 0); }
	return { up: up, down: down };
}

const methods = {
	status: {
		call: function(req) {
			let pi = pidinfo(), bs = stat(XRAY), key = `${bs?.mtime}:${bs?.size}`;
			// `xray version` only runs again when the binary changed
			if (xv.key != key) xv = { key: key, v: xray_version() };
			let problems = readjson(ETC + '/problems.json');
			return {
				running: pi.pid != null,
				pid: pi.pid ?? null,
				rss_kb: pi.rss_kb ?? null,
				uptime_s: pi.uptime_s ?? null,
				traffic: pi.pid != null ? traffic() : null,
				xray: {
					version: xv.v ?? null,
					latest: readjson(ETC + '/xray-latest.json')
				},
				job: lastjob(),
				geo: { geoip: fileinfo(SHARE + '/geo/geoip.dat'), geosite: fileinfo(SHARE + '/geo/geosite.dat') },
				problems: type(problems) == 'array' ? problems : []
			};
		}
	},

	zapret: {
		call: function(req) {
			let installed = !!stat('/etc/init.d/zapret2'), mark, queued = null;
			for (let l in split(readfile('/etc/zapret2/config') ?? '', '\n'))
				mark ??= match(l, /^\s*FILTER_MARK=["']?(0[xX][0-9a-fA-F]+|[0-9]+)/)?.[1];
			let procs = map(split(trim(run('pidof nfqws2').out), ' '), (p) => length(p) ? { pid: +p, ...procinfo(+p) } : null);
			procs = filter(procs, (p) => p);
			let nl = run('nft -t list table inet zapret2'), ds = stat('/lib/apk/db/installed')?.mtime;
			// the apk version only changes with the apk db
			if (zv.key != ds) zv = { key: ds, v: match(run('apk list -I zapret2').out, /^zapret2-(\S+)/)?.[1] };
			if (nl.ok) {
				queued = 0;
				for (let l in split(nl.out, '\n'))
					if (index(l, 'queue') >= 0) queued += +(match(l, /counter packets (\d+)/)?.[1] ?? 0);
			}
			return {
				installed: installed, running: length(procs) > 0,
				version: zv.v ?? null,
				filter_mark: mark ?? null, procs: procs, queued: queued
			};
		}
	},

	service: {
		args: { action: 'start' },
		call: function(req) {
			let a = req.args?.action;
			if (a != 'start' && a != 'stop' && a != 'restart') return { ok: false, msg: 'bad action' };
			// detached: a slow restart must not block rpcd; the UI re-reads status
			system(`( /etc/init.d/xcore-panel ${a} </dev/null >/dev/null 2>&1 & )`);
			return { ok: true, msg: a };
		}
	},

	update: {
		args: { what: 'sub', arg: '' },
		call: function(req) {
			let what = req.args?.what, arg = req.args?.arg, cmd;
			if (busy(RUN + '/job.lock')) return { started: false, msg: 'another job is running' };
			if (what == 'sub' && (!arg || match(arg, /^[A-Za-z0-9_]+$/))) cmd = 'sub' + (arg ? ' ' + arg : '');
			else if (what == 'geo') cmd = 'geo';
			else if (what == 'xray-check') cmd = 'xray check';
			else if (what == 'xray-install' && match(arg, /^v?[0-9A-Za-z._-]+$/)) cmd = 'xray install ' + arg;
			else return { started: false, msg: 'bad request' };
			system(`( ucode -L ${SHARE}/lib ${SHARE}/update.uc ${cmd} </dev/null >/dev/null 2>&1 & )`);
			return { started: true, msg: cmd };
		}
	},

	check: {
		args: { matches: [] },
		call: function(req) {
			let ms = req.args?.matches;
			if (type(ms) != 'array') return { results: [] };
			try {
				let cfg = load();
				return { results: map(ms, m => ({ match: m, error: type(m) == 'string' ? check_match(m, cfg.g, ETC) : 'invalid match' })) };
			} catch (e) {
				return { results: map(ms, m => ({ match: m, error: 'check failed' })) };
			}
		}
	},

	lookup: {
		args: { query: '' },
		call: function(req) {
			try {
				return lookup(req.args?.query, load(), { geosite: SHARE + '/geo/geosite.dat', geoip: SHARE + '/geo/geoip.dat', cache: RUN });
			} catch (e) {
				return { ok: false, error: 'lookup failed' };
			}
		}
	},

	// a link gives fields, fields give a link; reads no config
	link: {
		args: { link: '', fields: {} },
		call: function(req) {
			let a = req.args ?? {};
			try {
				if (type(a.link) == 'string' && a.link != '') {
					let r = parse(a.link);
					return r.error ? { ok: false, error: r.error } : { ok: true, fields: r.fields, summary: r.summary };
				}
				let r = build(a.fields);
				return r.error ? { ok: false, error: r.error } : { ok: true, link: r.link };
			} catch (e) {
				return { ok: false, error: 'link failed' };
			}
		}
	},

	log: {
		args: { lines: 200 },
		call: function(req) {
			let n = int(req.args?.lines) || 200, r = run(`logread -e 'xray|xcore-panel' | grep -v ' crond\\[' | tail -n ${n}`);
			// logread prints errors on stdout too; no log is an empty list
			return { lines: r.ok ? filter(split(r.out, '\n'), length) : [] };
		}
	}
};

return { "xcore-panel": methods };
