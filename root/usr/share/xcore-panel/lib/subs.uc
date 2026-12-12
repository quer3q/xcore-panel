// Subscription merge: keeps node section ids by name. Pure UCI logic, no network.
import { list } from 'config';

const P = 'xcore-panel';

// res: { nodes: [{ name, link }], skipped: n, error: str }. Returns true if nodes changed.
function merge(c, sec, res) {
	if (res.error || !length(res.nodes)) {
		c.set(P, sec, 'error', res.error || 'no nodes');
		return false;
	}
	let changed = false;
	function setv(s, k, v) {
		if (c.get(P, s, k) != v) { c.set(P, s, k, v); changed = true; }
	}

	let old = {};
	c.foreach(P, 'node', n => { if (n.subscription == sec) old[n.name] = n['.name']; });

	let refs = {};
	c.foreach(P, 'rule', r => { refs[r.target] = true; });
	c.foreach(P, 'acl', a => { refs[a.target] = true; });
	c.foreach(P, 'balancer', b => { refs[b.fallback] = true; for (let id in list(b.node)) refs[id] = true; });
	refs[c.get(P, 'main', 'default_target')] = true;

	let seen = {};
	for (let n in res.nodes) {
		let nm = n.name, k = 2;
		while (seen[nm]) nm = `${n.name} (${k++})`;
		seen[nm] = true;
		let sid = old[nm];
		if (sid) delete old[nm];
		else { sid = c.add(P, 'node'); changed = true; }
		setv(sid, 'name', nm);
		setv(sid, 'subscription', sec);
		setv(sid, 'link', n.link);
		if (c.get(P, sid, 'stale') != null) { c.delete(P, sid, 'stale'); changed = true; }
	}

	for (let nm, sid in old) {
		if (refs['node:' + sid] || refs[sid]) setv(sid, 'stale', '1');
		else { c.delete(P, sid); changed = true; }
	}

	c.set(P, sec, 'updated', '' + time());
	c.set(P, sec, 'count', '' + length(res.nodes));
	c.set(P, sec, 'skipped', '' + (res.skipped || 0));
	c.delete(P, sec, 'error');
	return changed;
}

export { merge };
