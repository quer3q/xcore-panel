import { merge } from 'subs';
import * as uci from 'uci';
import * as fs from 'fs';

function eq(a, b, msg) { if (a != b) { warn(`FAIL ${msg}: ${a} != ${b}\n`); exit(1); } }
function fresh() {
	system('rm -rf /tmp/subs_t; mkdir -p /tmp/subs_t');
	system('cp tests/fixtures/subs/xcore-panel /tmp/subs_t/xcore-panel');
	return uci.cursor('/tmp/subs_t');
}
function byname(c) {
	let m = {};
	c.foreach('xcore-panel', 'node', n => { if (n.subscription == 's1') m[n.name] = n; });
	return m;
}
const L = 'vless://00000000-0000-0000-0000-000000000000@example.com:443#';

let c = fresh();
merge(c, 's1', { nodes: [{ name: 'keep', link: L + 'new' }, { name: 'keep', link: L + 'dup' }, { name: 'fresh', link: L + 'f' }], skipped: 2 });
let m = byname(c);
eq(m['keep']['.name'], 'cfgkeep', 'section id kept');
eq(m['keep'].link, L + 'new', 'link updated');
eq(m['keep (2)'].link, L + 'dup', 'duplicate suffix');
eq(m['fresh'] != null, true, 'new node');
eq(m['gone-default'].stale, '1', 'default_target stale');
eq(m['gone-rule'].stale, '1', 'rule stale');
eq(m['gone-fallback'].stale, '1', 'fallback stale');
eq(m['gone-member'].stale, '1', 'balancer member stale');
eq(m['gone-unused'], null, 'unreferenced deleted');
eq(c.get('xcore-panel', 'other', 'name'), 'keep', 'other sub untouched');
eq(c.get('xcore-panel', 's1', 'count'), '3', 'count');
eq(c.get('xcore-panel', 's1', 'skipped'), '2', 'skipped');

// stale node comes back: stale cleared, same id
merge(c, 's1', { nodes: [{ name: 'gone-rule', link: L + 'back' }] });
eq(byname(c)['gone-rule']['.name'], 'cfgrule', 'returned node keeps id');
eq(byname(c)['gone-rule'].stale, null, 'stale cleared');

c = fresh();
eq(merge(c, 's1', { nodes: [], error: 'fetch failed' }), false, 'failed fetch no change');
eq(length(byname(c)), 6, 'failed fetch keeps nodes');
eq(c.get('xcore-panel', 's1', 'error'), 'fetch failed', 'error recorded');
merge(c, 's1', { nodes: [] });
eq(length(byname(c)), 6, 'empty keeps nodes');
print('subs ok\n');
