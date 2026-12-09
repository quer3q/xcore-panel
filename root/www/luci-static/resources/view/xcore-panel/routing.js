'use strict';
'require view';
'require uci';
'require ui';
'require dom';
'require xcore-panel.common as xp';

function summary(list) {
	var n = { geosite: 0, domain: 0, geoip: 0, cidr: 0, protocol: 0 }, out = [];
	(list || []).forEach(function(m) {
		if (!xp.isMatch(m)) return;
		var k = m.split(':')[0];
		if (k == 'geosite' || k == 'geoip' || k == 'protocol') n[k]++;
		else if (/^[0-9.]+(\/[0-9]+)?$/.test(m)) n.cidr++;
		else n.domain++;
	});
	[ [ 'geosite', 'geosite', 'geosite' ], [ 'domain', 'domain', 'domains' ], [ 'geoip', 'geoip', 'geoip' ], [ 'cidr', 'CIDR', 'CIDR' ], [ 'protocol', 'protocol', 'protocols' ] ]
		.forEach(function(k) { if (n[k[0]]) out.push('%d %s'.format(n[k[0]], n[k[0]] == 1 ? k[1] : k[2])); });
	return out.join(', ') || _('no matches');
}

return view.extend({
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), xp.status() ]);
	},

	render: function(data) {
		var self = this;
		this.problems = (data[1].problems || []).filter(function(p) { return p.level == 'error'; });
		this.body = E('div');
		this.held = null;
		[ 'keydown', 'keyup' ].forEach(function(t) { self.body.addEventListener(t, function(ev) { self.keys(ev); }); });
		this.draw();
		this.live = E('p', { 'class': 'visually-hidden', 'aria-live': 'polite' });
		return xp.page([ xp.header(data[1]), this.live, this.body ]);
	},

	addRule: function() {
		var sid = uci.add('xcore-panel', 'rule', xp.rid('r'));
		uci.set('xcore-panel', sid, 'name', _('New rule'));
		// Saved now so the rule page can load the section.
		return uci.save().then(function() { window.location.href = xp.ruleUrl(sid); })
			.catch(function(e) { xp.notify(e.message); });
	},

	// Moves a rule before or after another one, then redraws with focus on its grip.
	move: function(sid, other, after) {
		uci.move('xcore-panel', sid, other, after);
		this.draw();
		this.body.querySelector('button.handle[data-sid="%s"]'.format(sid))?.focus();
	},

	ruleName: function(sid) { return uci.get('xcore-panel', sid, 'name') || sid; },
	rank: function(sid) { return uci.sections('xcore-panel', 'rule').map(function(r) { return r['.name']; }).indexOf(sid) + 1; },

	// Mouse: the row is draggable only while the grip is held, so inputs in it keep text selection.
	dnd: function(tbody) {
		var self = this, drag = null,
		    clear = function() { tbody.querySelectorAll('tr').forEach(function(r) { r.classList.remove('drop-before', 'drop-after'); }); },
		    over = function(ev) { var tr = ev.target.closest('tr[data-sid]'); return drag && tr && tr.dataset.sid != drag ? tr : null; };
		tbody.addEventListener('mousedown', function(ev) { var tr = ev.target.closest('button.handle')?.closest('tr'); if (tr) tr.draggable = true; });
		tbody.addEventListener('dragstart', function(ev) {
			var tr = ev.target.closest('tr[data-sid]');
			if (!tr) return;
			drag = tr.dataset.sid;
			tr.classList.add('dragging');
			ev.dataTransfer.effectAllowed = 'move';
			ev.dataTransfer.setData('text/plain', drag);
		});
		tbody.addEventListener('dragover', function(ev) {
			var tr = over(ev);
			if (!tr) return;
			ev.preventDefault();
			var r = tr.getBoundingClientRect();
			clear();
			tr.classList.add(ev.clientY < r.top + r.height / 2 ? 'drop-before' : 'drop-after');
		});
		tbody.addEventListener('drop', function(ev) {
			var tr = over(ev);
			if (!tr) return;
			ev.preventDefault();
			var sid = drag, after = tr.classList.contains('drop-after');
			drag = null;
			self.move(sid, tr.dataset.sid, after);
			xp.stage();
			self.live.textContent = _('%s is now number %d').format(self.ruleName(sid), self.rank(sid));
		});
		tbody.addEventListener('dragend', function() { drag = null; clear(); tbody.querySelectorAll('tr[draggable]').forEach(function(r) { r.draggable = false; r.classList.remove('dragging'); }); });
		tbody.addEventListener('mouseup', function() { if (!drag) tbody.querySelectorAll('tr[draggable]').forEach(function(r) { r.draggable = false; }); });
	},

	// Keyboard on a grip: Space or Enter picks up and drops, arrows move, Escape puts it back. A drop that changed the order is staged.
	keys: function(ev) {
		var h = ev.target.closest('button.handle');
		if (!h) return;
		var self = this, sid = h.dataset.sid, rules = uci.sections('xcore-panel', 'rule'), ids = rules.map(function(r) { return r['.name']; }), i = ids.indexOf(sid), name = this.ruleName(sid);
		// Space also clicks on keyup; swallow it so the click does not stage.
		if (ev.type == 'keyup') { if (ev.key == ' ') ev.preventDefault(); return; }
		var redraw = function() { self.draw(); self.body.querySelector('button.handle[data-sid="%s"]'.format(sid))?.focus(); };
		if (ev.key == ' ' || ev.key == 'Enter') {
			ev.preventDefault();
			if (this.held && this.held.sid == sid) {
				var moved = this.held.from != i;
				this.held = null;
				redraw();
				if (moved) xp.stage();
				this.live.textContent = moved ? _('%s dropped at number %d').format(name, i + 1) : _('%s dropped, order unchanged').format(name);
			}
			else {
				this.held = { sid: sid, from: i };
				redraw();
				this.live.textContent = _('%s picked up at number %d. Arrows move, Space drops, Escape cancels.').format(name, i + 1);
			}
		}
		else if (this.held && this.held.sid == sid && (ev.key == 'ArrowUp' || ev.key == 'ArrowDown')) {
			ev.preventDefault();
			var up = ev.key == 'ArrowUp', j = up ? i - 1 : i + 1;
			if (j < 0 || j >= ids.length) return;
			uci.move('xcore-panel', sid, ids[j], !up);
			redraw();
			this.live.textContent = _('%s, number %d').format(name, j + 1);
		}
		else if (this.held && this.held.sid == sid && ev.key == 'Escape') {
			var rest = ids.filter(function(x) { return x != sid; }), from = this.held.from;
			if (from != i) uci.move('xcore-panel', sid, rest[from] || rest[rest.length - 1], !rest[from]);
			this.held = null;
			redraw();
			this.live.textContent = _('%s back at number %d').format(name, from + 1);
		}
	},

	banner: function(rules) {
		if (!this.problems.length) return '';
		return E('div', { 'class': 'banner', 'role': 'alert' }, [
			E('strong', _('The last config build found errors.')),
			E('ul', this.problems.map(function(p) {
				var r = rules.filter(function(r) { return r.name == p.rule; })[0];
				return E('li', [ r ? E('a', { 'href': xp.ruleUrl(r['.name']) }, p.rule) : p.rule, ': ', p.msg ]);
			}))
		]);
	},

	// Packet mark cell: a button that turns into an input. Enter or blur saves, Esc cancels.
	markCell: function(sid, name, r) {
		var self = this, cur = r.mark || '';
		var btn = E('button', { 'type': 'button', 'class': 'cell' + (cur ? '' : ' none'), 'aria-label': _('Packet mark of %s: %s. Edit.').format(name, cur || _('none')),
			'click': function() {
				var done = false, inp = E('input', { 'type': 'text', 'class': 'cell', 'value': cur, 'placeholder': _('none'), 'autocomplete': 'off', 'aria-label': _('Packet mark of %s').format(name) });
				var close = function() {
					done = true;
					self.draw();
					self.body.querySelector('[data-mark="%s"]'.format(sid))?.focus();
				};
				var err = E('span', { 'class': 'field-err', 'role': 'alert' });
				// Returns false and keeps the input open when the mark is invalid.
				var commit = function(quiet) {
					if (done) return;
					var v = inp.value.trim(), e = xp.markError(v);
					if (e) {
						inp.setAttribute('aria-invalid', 'true');
						inp.title = e;
						err.textContent = e;
						if (quiet) return;
						xp.notify(e);
						return close();
					}
					if (v != cur) uci.set('xcore-panel', sid, 'mark', v || null);
					close();
				};
				inp.addEventListener('keydown', function(ev) { if (ev.key == 'Enter') { ev.preventDefault(); commit(true); } else if (ev.key == 'Escape' && !done) close(); });
				inp.addEventListener('blur', function() { commit(false); });
				btn.replaceWith(inp, err);
				inp.focus();
				inp.select();
			}, 'data-mark': sid }, cur || _('none'));
		return btn;
	},

	draw: function() {
		var self = this, rules = uci.sections('xcore-panel', 'rule'),
		    add = E('button', { 'type': 'button', 'class': 'primary', 'click': ui.createHandlerFn(this, 'addRule') }, _('Add rule'));

		var rows = rules.map(function(r, i) {
			var sid = r['.name'], name = r.name || sid;
			// QUIC is only blocked for rules that go to a node or balancer.
			var quic = E('input', { 'type': 'checkbox', 'aria-label': _('Block QUIC for %s').format(name), 'change': function(ev) { uci.set('xcore-panel', sid, 'block_quic', ev.target.checked ? null : '0'); } });
			quic.checked = r.block_quic != '0';
			var qwhy = E('span', { 'class': 'visually-hidden', 'id': 'q-' + sid }, _('Only for rules that go to a node or balancer'));
			var gate = function(t) {
				var ok = /^(node|balancer):/.test(t);
				quic.disabled = !ok;
				quic.title = ok ? '' : qwhy.textContent;
				if (ok) quic.removeAttribute('aria-describedby'); else quic.setAttribute('aria-describedby', qwhy.id);
			};
			gate(r.target);
			var sel = xp.targetSelect(r.target, { 'id': 't-' + sid, 'change': function(ev) { uci.set('xcore-panel', sid, 'target', ev.target.value); gate(ev.target.value); } });
			var tr;
			var sw = xp.sw(sid, 'enabled', '1', { 'aria-label': _('Enable %s').format(name) }, function(on) { tr.classList.toggle('off', !on); });
			var held = self.held && self.held.sid == sid;
			tr = E('tr', { 'class': (r.enabled == '0' ? 'off' : '') + (held ? ' dragging' : ''), 'data-sid': sid }, [
				E('td', { 'class': 'grip' }, E('button', { 'type': 'button', 'class': 'handle', 'data-sid': sid, 'aria-pressed': String(!!held), 'aria-roledescription': _('drag handle'),
					'aria-label': _('Move %s. Space to pick up, arrows to move, Space to drop.').format(name) }, E('span', { 'aria-hidden': 'true' }, '\u2807'))),
				E('td', { 'class': 'sw' }, sw),
				E('td', { 'class': 'name' }, E('a', { 'class': 'rule-link', 'href': xp.ruleUrl(sid) }, [ name, E('span', { 'class': 'chev', 'aria-hidden': 'true' }, ' \u203A') ])),
				E('td', { 'class': 'sum' }, summary(r.match)),
				E('td', [ E('label', { 'class': 'visually-hidden', 'for': 't-' + sid }, _('%s goes to').format(name)), sel ]),
				E('td', { 'class': 'quic' }, [ quic, qwhy ]),
				E('td', [ self.markCell(sid, name, r) ])
			]);
			return tr;
		});

		var defSel = xp.targetSelect(xp.opt('default_target'), { 'id': 't-default', 'change': function(ev) { uci.set('xcore-panel', 'main', 'default_target', ev.target.value); } });
		rows.push(E('tr', { 'class': 'fixed' }, [
			E('td'), E('td'), E('td', { 'class': 'name' }, _('Everything else')), E('td'),
			E('td', [ E('label', { 'class': 'visually-hidden', 'for': 't-default' }, _('Everything else goes to')), defSel ]), E('td'), E('td')
		]));

		dom.content(this.body, [
			this.banner(rules),
			E('div', { 'class': 'head' }, [ add ]),
			E('div', { 'class': 'group' }, [
				rules.length ? '' : E('p', { 'class': 'empty' }, _('No rules yet, so everything goes where the last row says.')),
				E('div', { 'class': 'table-wrap' }, E('table', [
					E('thead', [ E('tr', [ E('th', [ E('span', { 'class': 'visually-hidden' }, _('Order')) ]), E('th', [ E('span', { 'class': 'visually-hidden' }, _('On')) ]), E('th', _('Rule')), E('th', _('Matches')), E('th', _('Goes to')), E('th', _('Block QUIC')), E('th', _('Packet mark')) ]) ]),
					E('tbody', rows)
				]))
			])
		]);
		this.dnd(this.body.querySelector('tbody'));
	},

	handleSave: function() { return uci.save(); },
	handleReset: null
});
