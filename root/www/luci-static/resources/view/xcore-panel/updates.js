'use strict';
'require view';
'require uci';
'require dom';
'require xcore-panel.common as xp';

var CRONS = { xray_cron: [ 'xray_auto', '0' ], geo_cron: [ 'geo_auto', '1' ], sub_cron: [ 'sub_auto', '1' ], restart_cron: [ 'restart_auto', '0' ] };
var URLS = [ 'geoip_url', 'geosite_url' ];

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), xp.status() ]);
	},

	render: function(data) {
		var self = this;
		this.st = data[1];
		this.body = E('div');
		this.draw();
		xp.watch(function(st) {
			var changed = JSON.stringify(st.job) != JSON.stringify(self.st.job);
			self.st = st;
			// Redraw only when the job changes, so inputs keep focus while editing.
			if (changed) self.draw();
		});
		return xp.page([ this.body ]);
	},

	set: function(o, v) { uci.set('xcore-panel', 'main', o, v || null); },

	run: function(what, arg) {
		var self = this;
		return xp.startJob(what, arg, function(job) { self.st.job = job; self.draw(); });
	},

	// Switch plus cron input; the input is disabled (value kept) while the switch is off.
	sched: function(auto, def, o, ph, label) {
		var self = this, c = xp.cronInput(xp.opt(o), function(v) { if (!xp.cronError(v)) self.set(o, v); }, 'c-' + o, ph, label), inp = c.querySelector('input');
		var sw = xp.sw('main', auto, def, { 'id': 'f-' + auto }, function(on) { inp.disabled = !on; inp.repaint(); });
		inp.disabled = !sw.checked;
		inp.repaint();
		return E('div', { 'class': 'inline' }, [ sw, c ]);
	},

	url: function(o) {
		var f = xp.field('main', o, function(v) { return v ? xp.urlError(v) : null; }, { 'id': 'u-' + o });
		f.root.className = 'stack wide';
		return f.root;
	},

	draw: function() {
		var self = this, st = this.st, x = st.xray || {}, job = st.job, busy = job && job.state == 'running', geo = st.geo || {}, latest = x.latest;
		var btn = function(label, fn, cls) { return E('button', { 'type': 'button', 'class': cls || null, 'disabled': busy ? '' : null, 'click': fn }, label); };
		var newer = latest && latest.tag && latest.tag.replace(/^v/, '') != x.version;
		var lbl = function(id, t) { return E('label', { 'for': id }, t); };
		var chan = E('select', { 'id': 'xray_prerelease', 'change': function(ev) { self.set('xray_prerelease', ev.target.value == '1' ? '1' : null); } },
			[ [ '0', _('Stable releases') ], [ '1', _('Include pre-releases') ] ].map(function(p) { return E('option', { 'value': p[0] }, p[1]); }));
		chan.value = xp.opt('xray_prerelease') == '1' ? '1' : '0';
		var geoRow = function(name, f) {
			return xp.row(name, f ? '%s, %s'.format(xp.mb(f.size / 1024), xp.date(f.mtime)) : _('Missing'), '', !f);
		};

		dom.content(this.body, [
			E('div', { 'role': 'status' }, xp.jobText(job)),
			E('div', { 'class': 'group' }, [
				E('h3', _('xray-core')),
				E('p', { 'class': 'ghint' }, _('Updates replace the bundled core. Reinstalling the package restores its own version.')),
				xp.row(_('Installed'), [ latest && latest.tag ? _('latest on GitHub: %s').format(latest.tag) : _('not checked yet') ].join(', '),
					E('div', { 'class': 'btns' }, [
						E('span', { 'class': 'mono' }, x.version || '-'),
						btn(_('Check'), function() { return self.run('xray-check'); }),
						newer ? btn(_('Install %s').format(latest.tag), function() {
							xp.confirm(_('Install %s?').format(latest.tag), _('This replaces the bundled xray-core. There is no rollback except reinstalling the package. The core restarts when the job ends.'), _('Install'), function() { return self.run('xray-install', latest.tag); }, true);
						}, 'primary') : ''
					])),
				xp.row(lbl('xray_prerelease', _('Release channel')), null, chan),
				xp.row(lbl('f-xray_auto', _('Update automatically')), _('Checks the channel on the schedule and installs a newer release.'), this.sched('xray_auto', '0', 'xray_cron', null, _('xray-core schedule')))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Geodata')),
				E('p', { 'class': 'ghint' }, _('Updates replace the bundled geodata. Reinstalling the package restores its own files.')),
				geoRow('geoip.dat', geo.geoip),
				geoRow('geosite.dat', geo.geosite),
				xp.row(lbl('u-geoip_url', _('geoip.dat link')), null, this.url('geoip_url')),
				xp.row(lbl('u-geosite_url', _('geosite.dat link')), null, this.url('geosite_url')),
				xp.row(lbl('f-geo_auto', _('Update automatically')), null, this.sched('geo_auto', '1', 'geo_cron', '0 3 * * 2', _('Geodata schedule'))),
				xp.row(_('Update now'), null, btn(_('Update now'), function() { return self.run('geo'); }))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Subscriptions')),
				xp.row(lbl('f-sub_auto', _('Update automatically')), null, this.sched('sub_auto', '1', 'sub_cron', '0 7 * * *', _('Subscriptions schedule'))),
				xp.row(_('Update all'), null, btn(_('Update all'), function() { return self.run('sub'); }))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Restart')),
				xp.row(lbl('f-restart_auto', _('Enabled')), _('Restarts the service on the schedule.'), this.sched('restart_auto', '0', 'restart_cron', '0 5 * * *', _('Restart schedule')))
			])
		]);
	}
}, xp.saveFlow(function() {
	return Object.keys(CRONS).filter(function(o) { return xp.opt(CRONS[o][0], CRONS[o][1]) != '0' && xp.cronError(xp.opt(o)); }).concat(URLS.filter(function(o) { return xp.opt(o) && xp.urlError(xp.opt(o)); }));
})));
