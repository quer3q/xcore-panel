'use strict';
'require view';
'require uci';
'require rpc';
'require dom';
'require xcore-panel.common as xp';

// Two declares: rpcd checks arg types, so a null link next to fields would be rejected.
var callParse = rpc.declare({ object: 'xcore-panel', method: 'link', params: [ 'link' ] });
var callBuild = rpc.declare({ object: 'xcore-panel', method: 'link', params: [ 'fields' ] });
var PROTO = { vless: 'VLESS', vmess: 'VMess', trojan: 'Trojan', shadowsocks: 'Shadowsocks', hysteria: 'Hysteria2', wireguard: 'WireGuard', socks: 'SOCKS', http: 'HTTP', masque: 'MASQUE' };
// Security a protocol allows; the first is the default.
var SEC = { vless: [ 'reality', 'tls', 'none' ], vmess: [ 'none', 'tls' ], trojan: [ 'tls', 'reality' ], shadowsocks: [ 'none', 'tls' ],
	socks: [ 'none', 'tls' ], http: [ 'none', 'tls' ], hysteria: [ 'tls' ], masque: [ 'tls' ], wireguard: [] };
var SECHINT = { hysteria: _('Hysteria2 always runs over QUIC with TLS.'), masque: _('MASQUE always uses TLS.'), trojan: _('Trojan needs TLS or REALITY.') };
var IDS = { address: 'addr', network: 'net', security: 'sec', protocol: 'proto' };
var cache = {};

function n1(n) { return n == 1 ? _('1 node') : _('%d nodes').format(n); }
function opts(l) { return l.map(function(o) { return typeof o == 'string' ? [ o, o ] : o; }); }

// One rpcd parse per link; a failed call is not cached.
function parse(link) {
	if (!cache[link]) cache[link] = callParse(link).catch(function(e) { delete cache[link]; return { ok: false, error: e.message }; });
	return cache[link];
}

// Form rows: label, hint, inputs { k: fields key, t: type, o: options, m: mono, ph, a: aria-label }, and when the row shows
// (p: protocols, t: transports, s: security). Rows of one key in several places share the key; only visible ones are read.
var X = [ 'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http' ];
var ROWS = [
	{ l: _('Server'), h: _('Address or domain, and port.'), f: [ { k: 'address' }, { k: 'port', t: 'number', a: _('Port') } ] },
	{ p: 'vless vmess', l: _('UUID'), f: [ { k: 'id', m: 1, ph: '00000000-0000-0000-0000-000000000000' } ] },
	{ p: 'vless', l: _('Flow'), h: _('Vision needs RAW with TLS or REALITY.'), f: [ { k: 'flow', t: 'select', o: [ [ '', _('None') ], 'xtls-rprx-vision', 'xtls-rprx-vision-udp443' ] } ] },
	{ p: 'vless', l: _('Encryption'), h: _('none, or the server\'s mlkem768x25519plus key string.'), f: [ { k: 'encryption', m: 1, ph: 'none' } ] },
	{ p: 'vmess', l: _('Encryption'), f: [ { k: 'vmess_security', t: 'select', o: [ 'auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero' ] } ] },
	{ p: 'trojan shadowsocks', l: _('Password'), f: [ { k: 'password' } ] },
	{ p: 'shadowsocks', l: _('Method'), f: [ { k: 'method', t: 'select', o: [ '2022-blake3-aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305', 'aes-128-gcm', 'aes-256-gcm', 'chacha20-poly1305', 'xchacha20-poly1305', 'none' ] } ] },
	{ p: 'shadowsocks', l: _('UDP over TCP'), h: _('For servers that block UDP.'), f: [ { k: 'uot', t: 'checkbox' } ] },
	{ p: 'socks http', l: _('User and password'), h: _('Leave empty when the server needs none.'), f: [ { k: 'user', ph: _('user'), a: _('User') }, { k: 'password', ph: _('password'), a: _('Password') } ] },
	{ p: 'hysteria', l: _('Auth password'), f: [ { k: 'password' } ] },
	{ p: 'hysteria', l: _('Obfuscation'), f: [ { k: 'obfs', t: 'select', o: [ [ '', _('None') ], 'salamander' ] }, { k: 'obfs_password', ph: _('obfuscation password'), a: _('Obfuscation password') } ] },
	{ p: 'hysteria', l: _('Port hopping'), h: _('A range such as 20000-50000 and the hop interval in seconds; empty uses the server port.'), f: [ { k: 'hop', m: 1 }, { k: 'hop_interval', ph: _('interval, s'), a: _('Hop interval') } ] },
	{ p: 'hysteria', l: _('Bandwidth, Mbps'), h: _('Up and down. Empty lets the server decide.'), f: [ { k: 'up', t: 'number', ph: _('up'), a: _('Upload Mbps') }, { k: 'down', t: 'number', ph: _('down'), a: _('Download Mbps') } ] },
	{ p: 'wireguard', l: _('Private key'), f: [ { k: 'secret_key', m: 1 } ] },
	{ p: 'wireguard', l: _('Peer public key'), f: [ { k: 'peer_public_key', m: 1 }, { k: 'psk', m: 1, ph: _('pre-shared key, optional'), a: _('Pre-shared key') } ] },
	{ p: 'wireguard', l: _('Local addresses'), h: _('The tunnel addresses the server gave you, comma separated.'), f: [ { k: 'local_address', m: 1, ph: '10.0.0.2/32, fd00::2/128' } ] },
	{ p: 'wireguard', l: _('MTU, reserved, keep alive'), f: [ { k: 'mtu', t: 'number', ph: '1420', a: _('MTU') }, { k: 'reserved', m: 1, ph: _('reserved, for example 0,0,0'), a: _('Reserved') }, { k: 'keepalive', t: 'number', ph: _('keep alive, s'), a: _('Keep alive') } ] },
	{ p: 'masque', l: _('Path and headers'), h: _('HTTP/3 or HTTP/2 comes from ALPN below.'), f: [ { k: 'masque_path', m: 1, ph: '/.well-known/masque/ip/*/*/' }, { k: 'masque_headers', t: 'textarea', ph: _('Header: value, one per line'), a: _('Custom headers') } ] },
	{ p: 'masque wireguard', l: _('DNS in the tunnel'), h: _('Optional.'), f: [ { k: 'remote_dns', m: 1, ph: '1.1.1.1, 1.0.0.1' } ] },
	{ sec: _('Transport'), p: X.join(' ') },
	{ p: X.join(' '), l: _('Type'), f: [ { k: 'network', t: 'select', o: [ [ 'raw', 'RAW (TCP)' ], [ 'xhttp', 'XHTTP' ], [ 'ws', 'WebSocket' ], [ 'grpc', 'gRPC' ], [ 'httpupgrade', 'HttpUpgrade' ], [ 'kcp', 'mKCP' ] ] } ] },
	{ t: 'raw', l: _('Header'), f: [ { k: 'header', t: 'select', o: [ 'none', 'http' ] } ] },
	{ t: 'xhttp ws httpupgrade', l: _('Host and path'), f: [ { k: 'host', ph: _('host'), a: _('Host') }, { k: 'path', m: 1, ph: '/', a: _('Path') } ] },
	{ t: 'xhttp', l: _('Mode'), f: [ { k: 'mode', t: 'select', o: [ 'auto', 'packet-up', 'stream-up', 'stream-one' ] } ] },
	{ t: 'xhttp', l: _('Extra'), h: _('JSON from the provider, optional.'), f: [ { k: 'extra', t: 'textarea', ph: '{ }' } ] },
	{ t: 'grpc', l: _('Service name and mode'), f: [ { k: 'service_name', m: 1 }, { k: 'grpc_mode', t: 'select', o: [ 'gun', 'multi' ], a: _('gRPC mode') } ] },
	{ t: 'kcp', l: _('Header, seed, MTU'), f: [ { k: 'header', t: 'select', o: [ 'none', 'srtp', 'utp', 'wechat-video', 'dtls', 'wireguard', 'dns' ] }, { k: 'seed', ph: _('seed'), a: _('Seed') }, { k: 'kcp_mtu', t: 'number', ph: '1350', a: _('MTU') } ] },
	{ sec: _('Security'), p: X.concat([ 'hysteria', 'masque' ]).join(' ') },
	{ p: X.concat([ 'hysteria', 'masque' ]).join(' '), l: _('Type'), hid: 'nf-sec-hint', f: [ { k: 'security', t: 'select', o: [ [ 'tls', 'TLS' ], [ 'reality', 'REALITY' ], [ 'none', _('None') ] ] } ] },
	{ s: 'tls reality', l: _('Server name (SNI)'), f: [ { k: 'sni' } ] },
	// fp: hidden for Hysteria2, whose QUIC TLS ignores uTLS fingerprints, so dropping one on save changes nothing
	{ s: 'tls reality', fp: 1, l: _('Fingerprint'), f: [ { k: 'fp', t: 'select', o: [ 'chrome', 'firefox', 'safari', 'edge', 'ios', 'android', 'random', 'randomized' ] } ] },
	{ s: 'tls', l: _('ALPN'), f: [ { k: 'alpn', t: 'select', o: [ [ '', _('Default') ], 'h3', 'h2', 'h3,h2', 'http/1.1', 'h2,http/1.1', 'h3,h2,http/1.1' ] } ] },
	{ s: 'tls', l: _('Pinned certificate SHA-256'), h: _('For a self-signed server. Optional.'), f: [ { k: 'pin', m: 1 } ] },
	{ s: 'tls', l: _('ECH config'), h: _('Optional.'), f: [ { k: 'ech', m: 1 } ] },
	{ s: 'reality', l: _('Public key and short ID'), f: [ { k: 'pbk', m: 1, ph: _('public key'), a: _('Public key') }, { k: 'sid', m: 1, ph: _('short id'), a: _('Short ID') } ] },
	{ s: 'reality', l: _('Spider X'), h: _('Optional.'), f: [ { k: 'spx', m: 1, ph: '/' } ] },
	{ s: 'reality', l: _('ML-DSA-65 key'), h: _('Only when the server signs with it.'), f: [ { k: 'mldsa', m: 1 } ] }
];

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return uci.load('xcore-panel');
	},

	render: function() {
		this.open = {};
		this.editing = null;
		this.dirty = false;
		this.form = this.buildForm();
		this.body = E('div');
		this.draw();
		return xp.page([ this.body ]);
	},

	usedBy: function(n) {
		var sid = n['.name'];
		return uci.sections('xcore-panel', 'rule').concat(uci.sections('xcore-panel', 'acl')).filter(function(r) { return r.target == 'node:' + sid; }).map(function(r) { return r.name || r['.name']; })
			.concat(uci.sections('xcore-panel', 'balancer').filter(function(b) { return b.fallback == sid || (b.node || []).indexOf(sid) >= 0; }).map(function(b) { return b.name || b['.name']; }));
	},

	// All edits go through here: staged into Unsaved Changes, then redrawn.
	changed: function() { this.dirty = true; xp.stage(); this.draw(); },

	// Protocol cell: chip and summary from rpcd, or the error.
	protoCell: function(link) {
		var td = E('td', { 'class': 'sum' }, '…');
		parse(link).then(function(r) {
			dom.content(td, r.ok ? [ E('span', { 'class': 'proto' }, PROTO[r.fields.protocol] || r.fields.protocol), ' ', E('span', { 'class': 'hint' }, r.summary) ] : E('span', { 'class': 'bad' }, r.error));
		});
		return td;
	},

	nodesTable: function(nodes, own) {
		var self = this;
		return E('div', { 'class': 'table-wrap' }, E('table', { 'class': 'nodes' }, [
			E('thead', [ E('tr', [ E('th', _('Node')), E('th', _('Protocol')), E('th', _('Server')), E('th', _('Used by')), E('th', E('span', { 'class': 'visually-hidden' }, _('Actions'))) ]) ]),
			E('tbody', nodes.map(function(n) {
				var used = self.usedBy(n), tds = self.protoCell(n.link || ''), addr = E('td', { 'class': 'addr' });
				parse(n.link || '').then(function(r) { if (r.ok) dom.content(addr, [ r.fields.address + ':' + r.fields.port ]); });
				return E('tr', [
					E('td', { 'class': 'name' }, [ n.name || n['.name'], n.stale == '1' ? [ ' ', E('span', { 'class': 'chip' }, _('stale')) ] : '' ]),
					tds, addr,
					E('td', { 'class': 'sum' }, used.length ? used.join(', ') : _('none')),
					E('td', { 'class': 'act' }, own ? [
						E('button', { 'type': 'button', 'class': 'small ghost', 'click': function() { self.edit(n); } }, _('Edit')),
						E('button', { 'type': 'button', 'class': 'small danger', 'click': function() { self.del(n, used); } }, _('Delete'))
					] : '')
				]);
			}))
		]));
	},

	// One group: header row, then the table (collapsed for subscriptions).
	group: function(key, label, info, nodes, own) {
		var self = this, open = own || !!this.open[key], id = 'ng-' + key;
		return E('div', { 'class': 'group' }, [
			E('div', { 'class': 'row' }, [
				E('div', { 'class': 'grow' }, [ E('span', { 'class': 'lbl' }, [ label ]), E('span', { 'class': 'hint' }, info) ]),
				own || !nodes.length ? '' : E('div', { 'class': 'btns' }, E('button', { 'type': 'button', 'class': 'small ghost', 'aria-expanded': String(open), 'aria-controls': id,
					'click': function() { self.open[key] = !open; self.draw(); } }, open ? _('Hide nodes') : _('Show nodes')))
			]),
			nodes.length ? E('div', { 'class': 'row col', 'id': id, 'hidden': open ? null : '' }, open ? this.nodesTable(nodes, own) : '') : ''
		]);
	},

	draw: function() {
		var self = this, nodes = uci.sections('xcore-panel', 'node'),
		    inUse = function(l) { return l.filter(function(n) { return self.usedBy(n).length; }).length; },
		    own = nodes.filter(function(n) { return !n.subscription; });
		dom.content(this.body, [
			E('div', { 'class': 'head' }, [ E('div', { 'class': 'btns' }, E('button', { 'type': 'button', 'class': 'primary', 'id': 'add-node', 'click': function() { self.showForm(null); } }, _('Add node'))) ]),
			this.form,
			E('div', uci.sections('xcore-panel', 'subscription').map(function(s) {
				var l = nodes.filter(function(n) { return n.subscription == s['.name']; }),
				    info = [ _('Subscription') ].concat(s.enabled == '0' ? [ _('off') ] : [], l.length ? [ n1(l.length), _('%d in use').format(inUse(l)) ] : [ _('no nodes') ]).join(', ');
				return self.group(s['.name'], s.name || s['.name'], info, l, false);
			})),
			this.group('own', _('Added here'), [ n1(own.length), inUse(own) ? _('%d in use').format(inUse(own)) : _('none in use') ].join(', '), own, true)
		]);
	},

	// The add/edit form, built once; draw() re-inserts it.
	buildForm: function() {
		var self = this, inputs = [], rows = [], seen = {};
		this.inputs = inputs;
		var mk = function(f, row) {
			var t = f.t || 'text', id = seen[f.k] ? null : 'nf-' + (IDS[f.k] || f.k.replace(/_/g, '-')), el;
			seen[f.k] = true;
			if (t == 'select') el = E('select', {}, opts(f.o).map(function(o) { return E('option', { 'value': o[0] }, [ o[1] ]); }));
			else if (t == 'textarea') el = E('textarea', { 'spellcheck': 'false', 'placeholder': f.ph || '' });
			else el = E('input', { 'type': t, 'autocomplete': 'off', 'placeholder': f.ph || '', 'min': f.k == 'port' ? '1' : null, 'max': f.k == 'port' ? '65535' : null });
			if (id) el.id = id;
			if (f.a) el.setAttribute('aria-label', f.a);
			if (f.m) el.classList.add('mono');
			inputs.push({ k: f.k, el: el, row: row });
			return el;
		};
		ROWS.forEach(function(r) {
			if (r.sec) { var h = E('h4', [ r.sec ]); rows.push({ r: r, el: h }); return; }
			var row = E('div', { 'class': 'row' }), els = r.f.map(function(f) { return mk(f, row); }),
			    ctl = els.length == 2 && r.f[0].t != 'textarea' && r.f[1].t != 'textarea' ? E('div', { 'class': 'two' }, els)
				: E('div', { 'class': 'stack' + (r.f.some(function(f) { return f.t == 'textarea'; }) ? ' wide' : '') }, els);
			dom.content(row, [ E('div', { 'class': 'grow' }, [ E('label', { 'class': 'lbl', 'for': els[0].id || null }, [ r.l ]),
				r.h || r.hid ? E('span', { 'class': 'hint', 'id': r.hid || null }, [ r.h || '' ]) : '' ]), ctl ]);
			rows.push({ r: r, el: row });
		});
		this.formRows = rows;
		this.el = function(k) { return inputs.filter(function(i) { return i.k == k; })[0].el; };

		this.links = E('textarea', { 'id': 'nf-links', 'spellcheck': 'false', 'placeholder': 'vless://…@example.com:443?type=xhttp&security=tls#Node name' });
		this.linksErr = E('p', { 'id': 'nf-links-err', 'class': 'field-err', 'role': 'alert', 'hidden': '' });
		this.err = E('p', { 'id': 'nf-err', 'class': 'field-err', 'role': 'alert', 'hidden': '' });
		this.nameIn = E('input', { 'type': 'text', 'id': 'nf-name', 'autocomplete': 'off' });
		this.proto = E('select', { 'id': 'nf-proto', 'change': function() { self.apply(); } },
			Object.keys(PROTO).map(function(p) { return E('option', { 'value': p }, [ PROTO[p] ]); }));
		[ 'network', 'security' ].forEach(function(k) { self.el(k).addEventListener('change', function() { self.apply(); }); });
		this.howBtns = [ [ 'link', _('From links') ], [ 'manual', _('Fill in') ] ].map(function(h) {
			return E('button', { 'type': 'button', 'data-how': h[0], 'aria-pressed': 'false', 'click': function() { self.setHow(h[0]); } }, [ h[1] ]);
		});
		this.howRow = xp.row(_('How'), null, E('div', { 'class': 'segmented', 'role': 'group', 'aria-label': _('How to add') }, this.howBtns));
		this.linkPane = E('div', [ xp.row(E('label', { 'for': 'nf-links' }, _('Links')),
			_('One per line: vless, vmess, trojan, ss, hysteria2, socks, http, wireguard. The name comes from the part after #.'),
			E('div', { 'class': 'stack wide' }, [ this.links, this.linksErr ])) ]);
		this.manualPane = E('div', [
			xp.row(E('label', { 'for': 'nf-name' }, _('Name')), null, E('div', { 'class': 'stack' }, [ this.nameIn ])),
			xp.row(E('label', { 'for': 'nf-proto' }, _('Protocol')), null, E('div', { 'class': 'stack' }, [ this.proto ]))
		].concat(rows.map(function(x) { return x.el; })));
		this.title = E('h3');
		this.submitBtn = E('button', { 'type': 'submit', 'class': 'primary' });
		return E('form', { 'class': 'group', 'id': 'node-form', 'hidden': '', 'submit': function(ev) { ev.preventDefault(); return self.submit(); } }, [
			this.title, this.howRow, this.linkPane, this.manualPane, this.err,
			E('div', { 'class': 'row' }, [ E('div', { 'class': 'grow' }), E('div', { 'class': 'btns' }, [
				E('button', { 'type': 'button', 'class': 'ghost', 'id': 'nf-cancel', 'click': function() { self.form.hidden = true; self.editing = null; } }, _('Cancel')),
				this.submitBtn ]) ])
		]);
	},

	setHow: function(h) {
		this.how = h;
		this.howBtns.forEach(function(b) { b.setAttribute('aria-pressed', String(b.dataset.how == h)); });
		this.linkPane.hidden = h != 'link';
		this.manualPane.hidden = h != 'manual';
		if (h == 'manual') this.apply();
	},

	// Shows the rows that fit the protocol, transport and security.
	apply: function() {
		var p = this.proto.value, allowed = SEC[p], sec = this.el('security'), net = this.el('network').value, x = X.indexOf(p) >= 0;
		Array.prototype.forEach.call(sec.options, function(o) { o.hidden = allowed.indexOf(o.value) < 0; });
		if (allowed.length && allowed.indexOf(sec.value) < 0) sec.value = allowed[0];
		sec.disabled = allowed.length < 2;
		var s = allowed.length ? sec.value : 'none', has = function(list, v) { return list.split(' ').indexOf(v) >= 0; };
		document.getElementById('nf-sec-hint') && (document.getElementById('nf-sec-hint').textContent = SECHINT[p] || '');
		this.formRows.forEach(function(x2) {
			var r = x2.r, show = (!r.p || has(r.p, p)) && (!r.t || (x && has(r.t, net))) && (!r.s || has(r.s, s)) && !(r.fp && p == 'hysteria');
			x2.el.hidden = !show;
		});
	},

	// Fields from the visible inputs only.
	collect: function() {
		var f = { name: this.nameIn.value.trim(), protocol: this.proto.value };
		this.inputs.forEach(function(i) {
			if (i.row.hidden) return;
			var v = i.el.type == 'checkbox' ? (i.el.checked ? '1' : '') : i.el.value.trim();
			if (i.k == 'port') v = +v || 0;
			if (v !== '' && f[i.k] == null) f[i.k] = v;
		});
		if (!f.name) f.name = f.address || '';
		return f;
	},

	fill: function(f) {
		this.nameIn.value = f.name || '';
		this.proto.value = f.protocol;
		this.inputs.forEach(function(i) {
			var v = f[i.k];
			if (i.el.type == 'checkbox') i.el.checked = v == '1';
			else if (i.el.tagName == 'SELECT') {
				if (v == null || v === '') { i.el.selectedIndex = 0; return; }
				// keep an imported value the list does not offer, so saving does not drop it
				if (![].some.call(i.el.options, function(o) { return o.value == v; })) i.el.appendChild(E('option', { 'value': v }, [ v ]));
				i.el.value = v;
			}
			else i.el.value = v != null ? v : '';
		});
	},

	showForm: function(n) {
		var self = this;
		this.editing = n ? n['.name'] : null;
		this.err.hidden = this.linksErr.hidden = true;
		this.title.textContent = n ? _('Edit node') : _('Add node');
		this.submitBtn.textContent = n ? _('Save') : _('Add');
		this.howRow.hidden = !!n;
		this.form.hidden = false;
		if (!n) {
			this.links.value = '';
			this.fill({ protocol: 'vless', port: 443, security: 'reality', fp: 'chrome', network: 'raw', encryption: 'none' });
			this.setHow('link');
			this.links.focus();
			return;
		}
		return parse(n.link || '').then(function(r) {
			self.fill(r.ok ? Object.assign({}, r.fields, { name: n.name || r.fields.name }) : { name: n.name, protocol: 'vless' });
			self.setHow('manual');
			if (!r.ok) { self.err.textContent = r.error; self.err.hidden = false; }
			self.nameIn.focus();
		});
	},

	edit: function(n) { return this.showForm(n); },

	addNode: function(name, link) {
		var sid = uci.add('xcore-panel', 'node', xp.rid('n'));
		uci.set('xcore-panel', sid, 'name', name);
		uci.set('xcore-panel', sid, 'link', link);
	},

	submit: function() {
		var self = this;
		if (this.how == 'link') {
			var lines = this.links.value.split('\n').map(function(l) { return l.trim(); }).filter(function(l) { return l; });
			if (!lines.length) { this.linksErr.textContent = _('Paste at least one link.'); this.linksErr.hidden = false; return; }
			return Promise.all(lines.map(parse)).then(function(rs) {
				var bad = rs.map(function(r, i) { return r.ok ? null : _('Line %d: %s').format(i + 1, r.error); }).filter(function(x) { return x; });
				if (bad.length) { self.linksErr.textContent = bad.join('\n'); self.linksErr.hidden = false; return; }
				rs.forEach(function(r, i) { self.addNode(r.fields.name || r.fields.address, lines[i]); });
				self.form.hidden = true;
				self.changed();
			});
		}
		var f = this.collect();
		return callBuild(f).then(function(r) {
			if (!r.ok) { self.err.textContent = r.error; self.err.hidden = false; return; }
			if (self.editing) { uci.set('xcore-panel', self.editing, 'name', f.name); uci.set('xcore-panel', self.editing, 'link', r.link); }
			else self.addNode(f.name, r.link);
			self.editing = null;
			self.form.hidden = true;
			self.changed();
		}).catch(function(e) { self.err.textContent = e.message; self.err.hidden = false; });
	},

	del: function(n, used) {
		var self = this, name = n.name || n['.name'];
		xp.confirmDelete(_('Delete node'), _('Delete "%s"?').format(name) + (used.length ? ' ' + _('Still in use by: %s. They will point at nothing.').format(used.join(', ')) : ''),
			function() { uci.remove('xcore-panel', n['.name']); self.dirty = true; self.draw(); });
	}
}, xp.saveFlow(function() { return []; }, function() { this.dirty = false; })));
