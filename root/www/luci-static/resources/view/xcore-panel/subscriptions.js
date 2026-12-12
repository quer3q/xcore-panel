'use strict';
'require view';
'require uci';
'require rpc';
'require dom';
'require xcore-panel.common as xp';

var callChanges = rpc.declare({ object: 'uci', method: 'changes', params: [ 'config' ], expect: { changes: [] } });

// passwall2's user agents: label, value. The first is the default.
var UAS = [
	[ 'v2rayN', 'v2rayN/9.99' ],
	[ 'PassWall2', 'passwall2' ],
	[ 'Clash.Meta', 'clash.meta/v9.99.99' ],
	[ 'Shadowrocket', 'Shadowrocket/9999 CFNetwork/3896.100.1.2.1 Darwin/27.0.0 iPhone19,7' ],
	[ 'Edge for Linux', 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0' ],
	[ 'Edge for Windows', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36 Edg/122.0.0.0' ]
];
var UA = UAS[0][1];

var V = {
	name: xp.nameError,
	url: xp.urlError
};

function n1(n) { return n == 1 ? _('1 node') : _('%d nodes').format(n); }

var callLink = rpc.declare({ object: 'xcore-panel', method: 'link', params: [ 'link' ] });
var PROTO = { vless: 'VLESS', vmess: 'VMess', trojan: 'Trojan', shadowsocks: 'Shadowsocks', hysteria: 'Hysteria2', wireguard: 'WireGuard', socks: 'SOCKS', http: 'HTTP', masque: 'MASQUE' };

// Fills a cell with the protocol chip and summary from rpcd; a bad link shows its error.
function protoCell(td, link) {
	callLink(link).then(function(r) {
		dom.content(td, r.ok ? [ E('span', { 'class': 'proto' }, PROTO[r.fields.protocol] || r.fields.protocol), ' ', r.summary ] : E('span', { 'class': 'bad' }, r.error));
	}).catch(function(e) { dom.content(td, E('span', { 'class': 'bad' }, e.message)); });
	return td;
}

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return uci.load('xcore-panel').then(function() { return xp.status(); });
	},

	render: function(st) {
		var self = this;
		this.job = st.job;
		this.open = {};
		this.editing = null;
		this.adding = false;
		this.dirty = false;
		this.jobLine = E('div', { 'role': 'status' }, xp.jobText(st.job));
		this.body = E('div');
		this.draw();
		xp.watch(function(s) {
			var was = self.job && self.job.state == 'running';
			self.job = s.job;
			dom.content(self.jobLine, xp.jobText(s.job));
			if (was && s.job.state != 'running') self.refresh();
		});
		return xp.page([ this.jobLine, this.body ]);
	},

	// Edits made here or staged earlier (unapplied) both count.
	pending: function() {
		var self = this;
		return callChanges('xcore-panel').then(function(c) { return self.dirty || c.length > 0; });
	},

	// A finished job rewrote the config; reload it unless edits would be lost.
	refresh: function() {
		var self = this;
		return this.pending().then(function(p) {
			if (p) return xp.notify(_('Subscriptions changed on the router. Reload the page to see them.'));
			uci.unload('xcore-panel');
			return uci.load('xcore-panel').then(function() { self.draw(); });
		});
	},

	touch: function(sid, opt, val) { uci.set('xcore-panel', sid, opt, val || null); this.dirty = true; },

	usedBy: function(n) {
		var sid = n['.name'];
		return uci.sections('xcore-panel', 'rule').concat(uci.sections('xcore-panel', 'acl')).filter(function(r) { return r.target == 'node:' + sid; }).map(function(r) { return r.name || r['.name']; })
			.concat(uci.sections('xcore-panel', 'balancer').filter(function(b) { return b.fallback == sid || (b.node || []).indexOf(sid) >= 0; }).map(function(b) { return b.name || b['.name']; }));
	},

	update: function(sid) {
		var self = this;
		return this.pending().then(function(p) {
			if (p) return xp.notify(_('Save and apply your changes first. Updates use the saved config.'));
			return xp.startJob('sub', sid, function(job) {
				self.job = job;
				dom.content(self.jobLine, xp.jobText(job));
				self.draw();
			});
		});
	},

	add: function(name, link, ua) {
		name = name.trim(); link = link.trim();
		if (xp.urlError(link)) return xp.notify(xp.urlError(link));
		if (!name) return xp.notify(_('Enter a name for the subscription.'));
		var sid = uci.add('xcore-panel', 'subscription', xp.rid('s'));
		uci.set('xcore-panel', sid, 'name', name);
		uci.set('xcore-panel', sid, 'url', link);
		uci.set('xcore-panel', sid, 'user_agent', ua.trim() || UA);
		uci.set('xcore-panel', sid, 'enabled', '1');
		this.dirty = true;
		this.adding = false;
		this.draw();
		return true;
	},

	confirmDelete: function(title, text, fn) {
		var self = this;
		xp.confirmDelete(title, text, function() { fn(); self.dirty = true; self.draw(); });
	},

	delSub: function(s) {
		var sid = s['.name'], nodes = uci.sections('xcore-panel', 'node').filter(function(n) { return n.subscription == sid; }),
		    used = [].concat.apply([], nodes.map(this.usedBy)).filter(function(x, i, a) { return a.indexOf(x) == i; });
		this.confirmDelete(_('Delete subscription'),
			_('Delete "%s" and its %d nodes?').format(s.name || sid, nodes.length) + (used.length ? ' ' + _('Still in use by: %s. They will point at nothing.').format(used.join(', ')) : ''),
			function() { nodes.forEach(function(n) { uci.remove('xcore-panel', n['.name']); }); uci.remove('xcore-panel', sid); });
	},

	// User agent select with passwall2's values plus Custom (free text). onchange gets the value.
	uaControl: function(id, cur, onchange) {
		var known = UAS.some(function(u) { return u[1] == cur; }),
		    sel = E('select', { 'id': id }, UAS.map(function(u) { return E('option', { 'value': u[1] }, u[0]); }).concat(E('option', { 'value': '' }, _('Custom')))),
		    txt = E('input', { 'type': 'text', 'id': id + '-custom', 'autocomplete': 'off', 'aria-label': _('Custom user agent'), 'value': known ? '' : cur });
		sel.value = known ? cur : '';
		txt.hidden = known;
		sel.addEventListener('change', function() {
			txt.hidden = sel.value != '';
			if (sel.value) onchange(sel.value); else { onchange(txt.value.trim() || UA); txt.focus(); }
		});
		txt.addEventListener('input', function() { onchange(txt.value.trim() || UA); });
		return E('div', { 'class': 'stack' }, [ sel, txt ]);
	},

	// Text input bound to one option; shows its error under the field.
	text: function(sid, opt, id, check) {
		var self = this;
		return xp.field(sid, opt, check, { 'id': id }, function() { self.dirty = true; }).root;
	},

	editor: function(s) {
		var self = this, sid = s['.name'],
		    on = xp.sw(sid, 'enabled', '1', { 'id': 'e-on-' + sid }, function() { self.dirty = true; });
		return [
			xp.row(E('label', { 'for': 'e-name-' + sid }, _('Name')), null, this.text(sid, 'name', 'e-name-' + sid, V.name)),
			xp.row(E('label', { 'for': 'e-on-' + sid }, _('Enabled')), null, on),
			xp.row(E('label', { 'for': 'e-url-' + sid }, _('Subscription link')), null, this.text(sid, 'url', 'e-url-' + sid, V.url)),
			xp.row(E('label', { 'for': 'e-ua-' + sid }, _('User agent')), _('What the provider sees when the router fetches the list.'),
				this.uaControl('e-ua-' + sid, s.user_agent || UA, function(v) { self.touch(sid, 'user_agent', v); }))
		];
	},

	nodesTable: function(nodes) {
		var self = this;
		if (!nodes.length) return E('p', { 'class': 'empty' }, _('No nodes. Update the subscription to fetch them.'));
		return E('div', { 'class': 'table-wrap' }, E('table', [
			E('thead', [ E('tr', [ E('th', _('Node')), E('th', _('Protocol')), E('th', _('Used by')) ]) ]),
			E('tbody', nodes.map(function(n) {
				var used = self.usedBy(n);
				return E('tr', [
					E('td', { 'class': 'name' }, [ n.name || n['.name'], n.stale == '1' ? [ ' ', E('span', { 'class': 'chip' }, _('stale')) ] : '' ]),
					protoCell(E('td', { 'class': 'sum' }, '…'), n.link || ''),
					E('td', { 'class': 'sum' }, used.length ? used.join(', ') : _('none'))
				]);
			}))
		]));
	},

	// One group per subscription: header row, then editor and node list when open.
	block: function(key, sub, list) {
		var self = this, open = !!this.open[key], edit = this.editing == key, running = this.job && this.job.state == 'running',
		    name = sub.name || key, ua = UAS.filter(function(u) { return u[1] == (sub.user_agent || UA); })[0],
		    btn = function(label, cls, fn, attrs) { return E('button', Object.assign({ 'type': 'button', 'class': 'small ' + cls, 'click': fn }, attrs || {}), label); },
		    info = [ n1(list.length), _('updated %s').format((sub.updated ? xp.date(sub.updated) : null) || _('never')), ua ? ua[0] : _('custom user agent') ].join(', ');
		return E('div', { 'class': 'group' }, [
			E('div', { 'class': 'row' }, [
				E('div', { 'class': 'grow' }, [
					E('span', { 'class': 'lbl' }, name + (sub.enabled == '0' ? ' (' + _('off') + ')' : '')),
					E('span', { 'class': 'hint' }, info),
					sub.error ? E('span', { 'class': 'hint warn' }, sub.error) : ''
				]),
				E('div', { 'class': 'btns' }, [
					btn(open ? _('Hide nodes') : _('Nodes'), 'ghost', function() { self.open[key] = !open; self.draw(); }, { 'aria-expanded': String(open) }),
					btn(edit ? _('Done') : _('Edit'), 'ghost', function() { self.editing = edit ? null : key; self.draw(); }, { 'aria-expanded': String(edit) }),
					btn(_('Delete'), 'danger', function() { self.delSub(sub); }),
					btn(_('Update'), '', function() { return self.update(key); }, { 'disabled': running ? '' : null })
				])
			]),
			edit ? E('div', { 'class': 'rows' }, this.editor(sub)) : '',
			open ? E('div', { 'class': 'row col' }, this.nodesTable(list)) : ''
		]);
	},

	addForm: function() {
		var self = this, ua = UA,
		    name = E('input', { 'type': 'text', 'id': 'add-name', 'autocomplete': 'off' }),
		    link = E('input', { 'type': 'text', 'id': 'add-link', 'autocomplete': 'off' });
		return E('form', { 'class': 'group', 'submit': function(ev) { ev.preventDefault(); self.add(name.value, link.value, ua); } }, [
			E('h3', _('Add subscription')),
			xp.row(E('label', { 'for': 'add-name' }, _('Name')), null, name),
			xp.row(E('label', { 'for': 'add-link' }, _('Subscription link')), null, link),
			xp.row(E('label', { 'for': 'add-ua' }, _('User agent')), null, this.uaControl('add-ua', ua, function(v) { ua = v; })),
			E('div', { 'class': 'row' }, [ E('div', { 'class': 'grow' }), E('div', { 'class': 'btns' }, [
				E('button', { 'type': 'button', 'class': 'ghost', 'click': function() { self.adding = false; self.draw(); } }, _('Cancel')),
				E('button', { 'type': 'submit', 'class': 'primary' }, _('Add'))
			]) ])
		]);
	},

	draw: function() {
		var self = this, subs = uci.sections('xcore-panel', 'subscription'), nodes = uci.sections('xcore-panel', 'node'),
		    running = this.job && this.job.state == 'running';
		dom.content(this.body, [
			E('div', { 'class': 'head' }, [
				E('div', { 'class': 'btns' }, [
					E('button', { 'type': 'button', 'click': function() { self.adding = true; self.draw(); document.getElementById('add-name').focus(); } }, _('Add')),
					E('button', { 'type': 'button', 'class': 'primary', 'disabled': running ? '' : null, 'click': function() { return self.update(''); } }, _('Update all'))
				])
			]),
			this.adding ? this.addForm() : '',
			subs.length || this.adding ? '' : E('div', { 'class': 'group' }, E('p', { 'class': 'empty' }, _('No subscriptions. Add a link from your VPN provider.'))),
			E('div', subs.map(function(s) { return self.block(s['.name'], s, nodes.filter(function(n) { return n.subscription == s['.name']; })); }))
		]);
	}
}, xp.saveFlow(function() {
	return uci.sections('xcore-panel', 'subscription').filter(function(s) { return V.name(s.name || '') || V.url(s.url || ''); })
		.map(function(s) { return s.name || s['.name']; });
}, function() { this.dirty = false; })));
