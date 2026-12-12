'use strict';
'require view';
'require uci';
'require ui';
'require dom';
'require network';
'require xcore-panel.common as xp';

return view.extend(Object.assign({ type: 'acl' }, xp.reorder, {
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), network.getHostHints() ]);
	},

	render: function(data) {
		var self = this;
		this.hints = data[1];
		this.body = E('div');
		this.held = null;
		[ 'keydown', 'keyup' ].forEach(function(t) { self.body.addEventListener(t, function(ev) { self.keys(ev); }); });
		this.draw();
		this.live = E('p', { 'class': 'visually-hidden', 'aria-live': 'polite' });
		return xp.page([ this.live, this.body ]);
	},

	addRule: function() {
		var sid = uci.add('xcore-panel', 'acl', xp.rid('a'));
		uci.set('xcore-panel', sid, 'name', _('New ACL rule'));
		// Saved now so the edit page can load the section.
		return uci.save().then(function() { window.location.href = xp.aclUrl(sid); })
			.catch(function(e) { xp.notify(e.message); });
	},

	// One source: hostname if known, else the raw value.
	label: function(s) {
		var h = this.hints, n = /^[0-9a-f:]{17}$/i.test(s) ? h.getHostnameByMACAddr(s.toUpperCase()) : /^[0-9.]+$/.test(s) ? h.getHostnameByIPAddr(s) : null;
		return n ? '%s (%s)'.format(n, s) : s;
	},

	devices: function(list) {
		var self = this, l = L.toArray(list);
		if (!l.length) return E('td', { 'class': 'sum' }, _('no devices'));
		var one = l.length == 1;
		return E('td', { 'class': 'sum', 'title': l.map(function(s) { return self.label(s); }).join(', ') }, [ one ? self.label(l[0]).replace(/ \(.*\)$/, '') : _('%d devices').format(l.length) ]);
	},

	// Target select with Routing rules and Bypass first; Direct is not a choice here.
	select: function(sel, attrs) {
		var s = xp.targetSelect(/^(rules|bypass)$/.test(sel) ? null : sel, attrs), o = function(v, t) { return E('option', { 'value': v }, t); };
		s.querySelector('option[value="direct"]')?.remove();
		s.insertBefore(o('rules', _('Routing rules')), s.firstChild);
		s.insertBefore(o('bypass', _('Bypass')), s.children[1]);
		s.value = sel || 'rules';
		return s;
	},

	draw: function() {
		var self = this, acls = uci.sections('xcore-panel', 'acl'),
		    add = E('button', { 'type': 'button', 'class': 'primary', 'click': ui.createHandlerFn(this, 'addRule') }, _('Add ACL rule'));

		var rows = acls.map(function(r) {
			var sid = r['.name'], name = r.name || sid, tr;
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
			var sel = self.select(r.target, { 'id': 't-' + sid, 'change': function(ev) { uci.set('xcore-panel', sid, 'target', ev.target.value); gate(ev.target.value); } });
			var sw = xp.sw(sid, 'enabled', '1', { 'aria-label': _('Enable %s').format(name) }, function(on) { tr.classList.toggle('off', !on); });
			var held = self.held && self.held.sid == sid;
			tr = E('tr', { 'class': (r.enabled == '0' ? 'off' : '') + (held ? ' dragging' : ''), 'data-sid': sid }, [
				E('td', { 'class': 'grip' }, E('button', { 'type': 'button', 'class': 'handle', 'data-sid': sid, 'aria-pressed': String(!!held), 'aria-roledescription': _('drag handle'),
					'aria-label': _('Move %s. Space to pick up, arrows to move, Space to drop.').format(name) }, E('span', { 'aria-hidden': 'true' }, '\u2807'))),
				E('td', { 'class': 'sw' }, sw),
				E('td', { 'class': 'name' }, E('a', { 'class': 'rule-link', 'href': xp.aclUrl(sid) }, [ name, E('span', { 'class': 'chev', 'aria-hidden': 'true' }, ' \u203A') ])),
				self.devices(r.source),
				E('td', [ E('label', { 'class': 'visually-hidden', 'for': 't-' + sid }, _('%s goes to').format(name)), sel ]),
				E('td', { 'class': 'quic' }, [ quic, qwhy ])
			]);
			return tr;
		});

		var hint = function(b, t) { return E('p', { 'class': 'hint' }, [ E('strong', b + ': '), t ]); };
		dom.content(this.body, [
			E('div', { 'class': 'head' }, [ add ]),
			E('div', { 'class': 'group' }, [
				acls.length ? '' : E('p', { 'class': 'empty' }, _('No ACL rules yet. Every device follows the Routing tab.')),
				E('div', { 'class': 'table-wrap' }, E('table', [
					E('thead', [ E('tr', [ E('th', [ E('span', { 'class': 'visually-hidden' }, _('Order')) ]), E('th', [ E('span', { 'class': 'visually-hidden' }, _('On')) ]), E('th', _('Rule')), E('th', _('Devices')), E('th', _('Goes to')), E('th', _('Block QUIC')) ]) ]),
					E('tbody', rows)
				]))
			]),
			E('div', { 'class': 'group' }, [ E('div', { 'class': 'row col' }, [
				hint(_('Routing rules'), _('the device follows the Routing tab.')),
				hint(_('Bypass'), _('no FakeDNS, no DoT/DoH block, no proxy; keeps internet while the core is down.')),
				hint(_('Node or balancer'), _('all the device\'s traffic goes there and the Routing tab is skipped.')),
				hint(_('Block'), _('the device gets no internet.'))
			]) ])
		]);
		this.dnd(this.body.querySelector('tbody'));
	}
}, xp.saveFlow(function() {
	// the generator rejects an enabled rule with no devices
	return uci.sections('xcore-panel', 'acl').filter(function(a) { return a.enabled != '0' && !(a.source || []).length; }).map(function(a) { return a.name || a['.name']; });
})));
