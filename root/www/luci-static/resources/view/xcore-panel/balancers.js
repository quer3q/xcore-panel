'use strict';
'require view';
'require uci';
'require dom';
'require xcore-panel.common as xp';

var STRATS = [
	[ 'random', _('Random') ],
	[ 'roundRobin', _('Round robin') ],
	[ 'leastPing', _('Least ping') ],
	[ 'leastLoad', _('Least load') ]
];

var V = {
	name: xp.nameError,
	probe: function(v) { return !v ? null : xp.urlError(v); },
	interval: function(v) { return !v || /^[0-9]+[smh]$/.test(v) ? null : _('Use a number and s, m or h, for example 5m.'); },
	expected: function(v) { return !v || /^[0-9]+$/.test(v) ? null : _('Use a whole number.'); },
	tolerance: function(v) { return !v || (/^[0-9]+$/.test(v) && +v <= 100) ? null : _('Use a percent from 0 to 100.'); }
};

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return uci.load('xcore-panel');
	},

	render: function() {
		this.editing = null;
		this.body = E('div');
		this.draw();
		return xp.page([ this.body ]);
	},

	nodeName: function(sid) {
		var n = uci.get('xcore-panel', sid);
		return n ? n.name || sid : _('Missing: %s').format(sid);
	},

	add: function() {
		var sid = uci.add('xcore-panel', 'balancer', xp.rid('b'));
		uci.set('xcore-panel', sid, 'name', _('New balancer'));
				this.editing = sid;
		this.draw();
		document.getElementById('b-name-' + sid).select();
	},

	del: function(b) {
		var self = this, sid = b['.name'],
		    used = uci.sections('xcore-panel', 'rule').concat(uci.sections('xcore-panel', 'acl')).filter(function(r) { return r.target == 'balancer:' + sid; }).map(function(r) { return r.name || r['.name']; });
		xp.confirmDelete(_('Delete balancer'),
			_('Delete "%s"?').format(b.name || sid) + (used.length ? ' ' + _('Still in use by: %s. They will point at nothing.').format(used.join(', ')) : ''),
			function() { uci.remove('xcore-panel', sid); self.draw(); });
	},

	// Text input for one option; the placeholder shows the default.
	text: function(sid, opt, check, ph) {
		return xp.field(sid, opt, check, { 'id': 'b-%s-%s'.format(opt, sid), 'placeholder': ph || null }).root;
	},

	// Node multi-select grouped by subscription.
	nodes: function(b) {
		var sid = b['.name'], chosen = b.node || [];
		var sel = E('select', { 'id': 'b-node-' + sid, 'multiple': '', 'size': '6', 'aria-describedby': 'b-node-hint-' + sid },
			xp.nodeGroups(function(n, label) { return E('option', { 'value': n['.name'] }, label); }));
		Array.prototype.forEach.call(sel.options, function(o) { o.selected = chosen.indexOf(o.value) >= 0; });
		sel.addEventListener('change', function() {
			uci.set('xcore-panel', sid, 'node', Array.prototype.filter.call(sel.options, function(o) { return o.selected; }).map(function(o) { return o.value; }));
		});
		return sel;
	},

	form: function(b) {
		var sid = b['.name'], self = this, lazy = [], toggle = function() { lazy.forEach(function(r) { r.hidden = strat.value != 'leastLoad'; }); };
		var strat = E('select', { 'id': 'b-strategy-' + sid, 'change': function(ev) {
			uci.set('xcore-panel', sid, 'strategy', ev.target.value);
			toggle();
		} }, STRATS.map(function(s) { return E('option', { 'value': s[0] }, s[1]); }));
		strat.value = b.strategy || 'random';
		var fb = E('select', { 'id': 'b-fallback-' + sid, 'change': function(ev) { uci.set('xcore-panel', sid, 'fallback', ev.target.value || null); } },
			[ E('option', { 'value': '' }, _('None')) ].concat(uci.sections('xcore-panel', 'node').map(function(n) { return E('option', { 'value': n['.name'] }, n.name || n['.name']); })));
		fb.value = b.fallback || '';
		var load = function(label, opt, check, hint, ph) {
			var r = xp.row(E('label', { 'for': 'b-%s-%s'.format(opt, sid) }, label), hint, self.text(sid, opt, check, ph));
			lazy.push(r);
			return r;
		};
		var rows = [
			xp.row(E('label', { 'for': 'b-name-' + sid }, _('Name')), null, this.text(sid, 'name', V.name)),
			xp.row(E('label', { 'for': 'b-node-' + sid }, _('Nodes')), E('span', { 'id': 'b-node-hint-' + sid }, _('Ctrl or Cmd click picks several.')), this.nodes(b)),
			xp.row(E('label', { 'for': 'b-strategy-' + sid }, _('Strategy')), _('Least ping and least load probe the nodes; the others pick without measuring.'), strat),
			xp.row(E('label', { 'for': 'b-fallback-' + sid }, _('Fallback node')), _('Used when no node answers the probe.'), fb),
			xp.row(E('label', { 'for': 'b-probe_url-' + sid }, _('Probe URL')), _('Empty: the built-in link.'), this.text(sid, 'probe_url', V.probe, 'https://www.google.com/generate_204')),
			xp.row(E('label', { 'for': 'b-probe_interval-' + sid }, _('Probe interval')), _('Default 5m.'), this.text(sid, 'probe_interval', V.interval, '5m')),
			load(_('Expected nodes'), 'expected', V.expected, _('How many of the best nodes share the load.'), '1'),
			load(_('Tolerance, %'), 'tolerance', V.tolerance, _('Nodes within this percent of the best count as equal.'), '0')
		];
		toggle();
		return rows;
	},

	draw: function() {
		var self = this, bals = uci.sections('xcore-panel', 'balancer');
		dom.content(this.body, [
			E('div', { 'class': 'head' }, [
				E('button', { 'type': 'button', 'class': 'primary', 'click': function() { self.add(); } }, _('Add balancer'))
			]),
			bals.length ? '' : E('div', { 'class': 'group' }, E('p', { 'class': 'empty' }, _('No balancers yet.'))),
			E('div', bals.map(function(b) {
				var sid = b['.name'], edit = self.editing == sid, n = b.node || [],
				    st = STRATS.filter(function(s) { return s[0] == (b.strategy || 'random'); })[0];
				return E('div', { 'class': 'group' }, [
					E('div', { 'class': 'row' }, [
						E('div', { 'class': 'grow' }, [
							E('span', { 'class': 'lbl' }, b.name || sid),
							E('span', { 'class': 'hint' }, [ st ? st[1] : b.strategy, _('%d nodes').format(n.length), b.fallback ? _('fallback %s').format(self.nodeName(b.fallback)) : _('no fallback') ].join(', ')),
							n.length ? '' : E('span', { 'class': 'hint warn' }, _('No nodes picked.'))
						]),
						E('div', { 'class': 'btns' }, [
							E('button', { 'type': 'button', 'class': 'small ghost', 'aria-expanded': String(edit), 'click': function() { self.editing = edit ? null : sid; self.draw(); } }, edit ? _('Done') : _('Edit')),
							E('button', { 'type': 'button', 'class': 'small danger', 'click': function() { self.del(b); } }, _('Delete'))
						])
					]),
					edit ? E('div', { 'class': 'rows' }, self.form(b)) : ''
				]);
			}))
		]);
	}
}, xp.saveFlow(function() {
	return uci.sections('xcore-panel', 'balancer').filter(function(b) {
		return V.name(b.name || '') || !(b.node || []).length || V.probe(b.probe_url || '') || V.interval(b.probe_interval || '') ||
			(b.strategy == 'leastLoad' && (V.expected(b.expected || '') || V.tolerance(b.tolerance || '')));
	}).map(function(b) { return b.name || b['.name']; });
})));
