'use strict';
'require view';
'require uci';
'require dom';
'require xcore-panel.common as xp';

return view.extend({
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), xp.zapret() ]);
	},

	render: function(data) {
		var self = this;
		this.body = E('div');
		this.draw(data[1]);
		xp.every(function() { return xp.zapret().then(function(z) { self.draw(z); }); });
		return xp.page([ this.body ]);
	},

	// Rules whose packet mark shares a bit with FILTER_MARK.
	linked: function(mark) {
		var m = xp.markNum(mark);
		return !m ? [] : uci.sections('xcore-panel', 'rule').filter(function(r) { return r.mark && (xp.markNum(r.mark) & m); });
	},

	draw: function(z) {
		if (!z.installed)
			return dom.content(this.body, E('div', { 'class': 'group' }, E('div', { 'class': 'empty' }, [
				E('h3', _('zapret2 is not installed')),
				E('p', _('Install the zapret2 package to bypass DPI for sites that block a direct connection.'))
			])));

		var rules = this.linked(z.filter_mark), procs = z.procs || [], next = E('div');
		// Redraw only when the rendered markup changed, so focus and the status pill stay put.
		dom.content(next, [
			E('div', { 'class': 'group' }, [
				E('h3', _('Status')),
				xp.row(_('State'), null, E('span', { 'class': 'pill' + (z.running ? '' : ' off'), 'role': 'status' }, z.running ? _('Running') : _('Stopped'))),
				xp.row(_('nfqws2 processes'), procs.length ? null : _('None running.'), procs.length ? E('div', { 'class': 'procs' }, procs.map(function(p) {
					return E('span', { 'class': 'mono' }, _('pid %d, %s, up %s').format(p.pid, xp.mb(p.rss_kb || 0), xp.age(p.uptime_s || 0)));
				})) : ''),
				xp.row(_('Version'), null, E('span', { 'class': 'mono' }, z.version || _('unknown'))),
				xp.row(_('Queued packets'), _('Packets sent to nfqws2 since it started.'), E('span', { 'class': 'mono' }, z.queued != null ? String(z.queued) : _('unknown')))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('How it connects')),
				E('p', { 'class': 'ghint' }, _('xray-core dials these connections with the mark, and zapret2 queues the marked packets.')),
				xp.row(_('FILTER_MARK'), _('From /etc/zapret2/config.'), E('span', { 'class': 'mono' }, z.filter_mark || _('not set'))),
				rules.length ? xp.row(_('Rules with the mark'), null, E('div', { 'class': 'procs' }, rules.map(function(r) {
					return E('a', { 'href': xp.ruleUrl(r['.name']) }, r.name || r['.name']);
				}))) : xp.row(_('Rules with the mark'), z.filter_mark ? _('No rule carries the mark, so no connection from xray-core reaches zapret2. Set the mark on a rule under Routing.') : _('FILTER_MARK is not set in the zapret2 config.'), '', true)
			])
		]);
		if (next.innerHTML != this.body.innerHTML) dom.content(this.body, Array.from(next.childNodes));
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
