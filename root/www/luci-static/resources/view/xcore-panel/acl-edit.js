'use strict';
'require view';
'require uci';
'require dom';
'require network';
'require xcore-panel.common as xp';

var SYNTAX = [
	[ '02:00:00:00:00:01', 'a MAC' ], [ '192.0.2.10', 'one address' ],
	[ '192.0.2.64/26', 'a CIDR' ], [ '192.0.2.20-192.0.2.30', 'a range' ]
];

// Same shapes as lib/check.uc.
function ip4(s) { return /^(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$/.test(s) && s.split('.').every(function(o) { return +o <= 255; }); }
function num(s) { return s.split('.').reduce(function(a, o) { return a * 256 + +o; }, 0); }
function valid(s) {
	var m;
	if (/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/i.test(s) || ip4(s)) return true;
	if ((m = /^(.+)\/(0|[1-9]\d?)$/.exec(s))) return ip4(m[1]) && +m[2] <= 32;
	if ((m = /^(.+)-(.+)$/.exec(s))) return ip4(m[1]) && ip4(m[2]) && num(m[1]) <= num(m[2]);
	return false;
}

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), network.getHostHints() ]);
	},

	render: function(data) {
		var self = this, sid = L.env.requestpath[L.env.requestpath.length - 1], r = uci.get('xcore-panel', sid), hints = data[1];
		this.sid = sid;
		var back = E('div', { 'class': 'back' }, [ E('button', { 'type': 'button', 'class': 'primary', 'click': function() { location.href = L.url('admin/services/xcore-panel/acl'); } }, [ E('span', { 'aria-hidden': 'true' }, [ '\u2039 ' ]), _('Back to ACL') ]) ]);
		if (!r || r['.type'] != 'acl')
			return xp.page([ back, E('p', _('This rule does not exist.')) ]);

		var list = E('div'), err = E('span', { 'class': 'field-err', 'role': 'alert' });
		var all = uci.sections('xcore-panel', 'acl'), pos = all.findIndex(function(x) { return x['.name'] == sid; }) + 1;
		var title = E('h2', [ r.name || sid ]);
		var name = E('input', { 'type': 'text', 'id': 'f-name', 'autocomplete': 'off', 'value': r.name || '', 'input': function(ev) { title.textContent = ev.target.value || sid; uci.set('xcore-panel', sid, 'name', ev.target.value || null); } });
		var on = xp.sw(sid, 'enabled', '1', { 'id': 'f-enabled' });
		this.fields = { name: name };

		var src = function() { return L.toArray(uci.get('xcore-panel', sid, 'source')); };
		var put = function(l) { uci.set('xcore-panel', sid, 'source', l.length ? l : null); draw(); xp.stage(); };
		var add = function(v) { if (src().indexOf(v) < 0) put(src().concat(v)); };
		var draw = function() {
			dom.content(list, src().map(function(s) {
				var mac = /:/.test(s), n = mac ? hints.getHostnameByMACAddr(s.toUpperCase()) : ip4(s) ? hints.getHostnameByIPAddr(s) : null;
				return E('div', { 'class': 'row' }, [
					E('div', { 'class': 'grow' }, [ E('span', { 'class': mac && n ? 'lbl' : 'lbl mono' }, [ mac && n ? n : s ]), mac && n ? E('span', { 'class': 'hint mono' }, [ s ]) : '' ]),
					E('button', { 'type': 'button', 'class': 'ghost', 'aria-label': _('Remove %s').format(s), 'click': function() { put(src().filter(function(x) { return x != s; })); } }, _('Remove'))
				]);
			}));
		};
		draw();

		var pick = E('select', { 'id': 'f-pick' }, hints.getMACHints().map(function(h) {
			var ip = hints.getIPAddrByMACAddr(h[0]);
			return E('option', { 'value': h[0] }, [ [ h[1], h[0], ip != h[1] ? ip : null ].filter(Boolean).join('  ') ]);
		}));
		var free = E('input', { 'type': 'text', 'id': 'f-src', 'autocomplete': 'off', 'placeholder': '192.0.2.64/26' });
		var addFree = function() {
			var v = free.value.trim();
			if (!v) return;
			var bad = !valid(v);
			err.textContent = bad ? _('Not a MAC, IPv4, CIDR or a-b range.') : '';
			free.setAttribute('aria-invalid', String(bad));
			if (bad) return;
			free.value = '';
			add(v.toLowerCase());
		};
		free.addEventListener('keydown', function(ev) { if (ev.key == 'Enter') { ev.preventDefault(); addFree(); } });
		free.addEventListener('input', function() { err.textContent = ''; free.setAttribute('aria-invalid', 'false'); });

		var del = function() {
			xp.confirmDelete(_('Delete rule'), _('Delete \"%s\"? This cannot be undone once saved.').format(r.name || sid), function() {
				uci.remove('xcore-panel', sid);
				return uci.save().then(function() { window.location.href = L.url('admin/services/xcore-panel/acl'); });
			});
		};

		return xp.page([
			back,
			E('div', { 'class': 'head' }, [
				E('div', [ title, E('p', _('ACL rule %d of %d. Where it goes is set on the ACL page.').format(pos, all.length)) ]),
				E('button', { 'type': 'button', 'class': 'danger', 'click': del }, _('Delete rule'))
			]),
			E('div', { 'class': 'group' }, [
				xp.row(E('label', { 'for': 'f-name' }, _('Name')), null, name),
				xp.row(E('label', { 'for': 'f-enabled' }, _('Enabled')), null, on)
			]),
			E('div', { 'class': 'group', 'id': 'devs' }, [
				E('h3', _('Devices')), list,
				E('div', { 'class': 'row' }, [ E('div', { 'class': 'grow' }, E('span', { 'class': 'lbl' }, E('label', { 'for': 'f-pick' }, _('Pick a known device')))), pick,
					E('button', { 'type': 'button', 'id': 'add-pick', 'click': function() { if (pick.value) add(pick.value.toLowerCase()); } }, _('Add')) ]),
				E('div', { 'class': 'row' }, [ E('div', { 'class': 'grow' }, [ E('span', { 'class': 'lbl' }, E('label', { 'for': 'f-src' }, _('MAC, IP, CIDR or range'))), err ]), free,
					E('button', { 'type': 'button', 'id': 'add-src', 'click': addFree }, _('Add')) ])
			]),
			E('p', { 'class': 'hint' }, _('First matching ACL rule wins, top to bottom. Phones with a private Wi-Fi address need a fixed one for this network.')),
			E('div', { 'class': 'group' }, [
				E('h3', _('Source syntax')),
				E('dl', { 'class': 'syntax' }, SYNTAX.reduce(function(a, s) { return a.concat(E('dt', s[0]), E('dd', _(s[1]))); }, []))
			])
		]);
	}
}, xp.saveFlow(function() {
	var f = this.fields;
	var r = uci.get('xcore-panel', this.sid) || {};
	return !f ? [ _('this rule') ] : [ !f.name.value.trim() && _('name'), r.enabled != '0' && !(r.source || []).length && _('devices') ].filter(Boolean);
})));
