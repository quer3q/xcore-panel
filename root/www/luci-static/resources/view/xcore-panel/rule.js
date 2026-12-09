'use strict';
'require view';
'require uci';
'require dom';
'require xcore-panel.common as xp';

var SYNTAX = [
	[ 'geosite:google', 'a category from geosite.dat' ], [ 'geosite:google@cn', 'only entries with that attribute' ],
	[ 'domain:example.com', 'the domain and its subdomains' ], [ 'full:example.com', 'exactly this name' ],
	[ 'keyword:tracker', 'names containing the word' ], [ 'regexp:\\.example$', 'a regular expression' ],
	[ 'geoip:telegram', 'an IP set from geoip.dat; geoip:!ru negates' ], [ '203.0.113.0/24', 'an IP or a CIDR' ],
	[ 'protocol:bittorrent', 'sniffed protocol; also http, tls, quic' ]
];

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return Promise.all([ uci.load('xcore-panel'), xp.status() ]);
	},

	render: function(data) {
		var self = this, sid = L.env.requestpath[L.env.requestpath.length - 1], r = uci.get('xcore-panel', sid);
		this.sid = sid;
		var back = E('a', { 'class': 'back', 'href': L.url('admin/services/xcore-panel/routing') }, _('Back to routing'));
		if (!r || r['.type'] != 'rule')
			return xp.page([ back, E('p', _('This rule does not exist.')) ]);

		var set = function(opt) { return function(ev) { uci.set('xcore-panel', sid, opt, ev.target.value || null); }; };
		var rules = uci.sections('xcore-panel', 'rule'), pos = rules.findIndex(function(x) { return x['.name'] == sid; }) + 1;
		var title = E('h2', r.name || sid), check = E('ul', { 'class': 'check', 'aria-live': 'polite' });
		var markErr = E('span', { 'class': 'field-err', 'role': 'alert' });
		var ta = E('textarea', { 'id': 'f-match', 'name': 'matches', 'spellcheck': 'false', 'autocomplete': 'off', 'aria-label': _('Matches, one per line') }, (r.match || []).join('\n'));
		var name = E('input', { 'type': 'text', 'id': 'f-name', 'autocomplete': 'off', 'value': r.name || '', 'input': function(ev) { title.textContent = ev.target.value || sid; set('name')(ev); } });
		var mark = E('input', { 'type': 'text', 'id': 'f-mark', 'autocomplete': 'off', 'placeholder': _('none'), 'value': r.mark || '', 'input': function(ev) { if (!self.showMark(ev.target, markErr)) set('mark')(ev); } });
		var on = xp.sw(sid, 'enabled', '1', { 'id': 'f-enabled' });
		var quic = E('input', { 'type': 'checkbox', 'id': 'f-block_quic', 'change': function(ev) { uci.set('xcore-panel', sid, 'block_quic', ev.target.checked ? null : '0'); } });
		quic.checked = r.block_quic != '0';
		var net = E('select', { 'id': 'f-network', 'change': set('network') }, [ [ 'tcp,udp', _('TCP and UDP') ], [ 'tcp', _('TCP') ], [ 'udp', _('UDP') ] ].map(function(o) { return E('option', { 'value': o[0] }, o[1]); }));
		net.value = r.network || 'tcp,udp';
		this.fields = { name: name, mark: mark, markErr: markErr };

		var seq = 0, timer;
		// Comments and blank lines stay in the list but are not checked.
		var rows = function() {
			var all = ta.value.split('\n').map(function(l) { return l.trim(); });
			while (all.length && !all[all.length - 1]) all.pop();
			return all;
		};
		var run = function() {
			var all = rows(), at = [], n = ++seq;
			var lines = all.filter(function(l, i) { if (!xp.isMatch(l)) return false; at.push(i + 1); return true; });
			if (!lines.length) return dom.content(check, E('li', { 'class': 'muted' }, _('No matches yet.')));
			xp.check(lines).then(function(res) {
				if (n != seq) return;
				var bad = res.map(function(x, i) { return Object.assign({ line: at[i] }, x); }).filter(function(x) { return x.error; });
				dom.content(check, bad.length ? bad.map(function(x) { return E('li', { 'class': 'bad' }, _('Line %d, %s: %s').format(x.line, x.match, x.error)); }).concat(E('li', _('%d of %d entries have errors.').format(bad.length, lines.length)))
					: E('li', { 'class': 'ok' }, _('%d entries. Every name and address checks out.').format(lines.length)));
			}).catch(function(e) { dom.content(check, E('li', { 'class': 'bad' }, e.message)); });
		};
		ta.addEventListener('input', function() { var all = rows(); uci.set('xcore-panel', sid, 'match', all.length ? all : null); clearTimeout(timer); timer = setTimeout(run, 400); });
		run();
		this.showMark(mark, markErr);

		var del = function() {
			xp.confirmDelete(_('Delete rule'), _('Delete "%s"? This cannot be undone once saved.').format(r.name || sid), function() {
				uci.remove('xcore-panel', sid);
				return uci.save().then(function() { window.location.href = L.url('admin/services/xcore-panel/routing'); });
			});
		};

		return xp.page([
			back,
			E('div', { 'class': 'head' }, [
				E('div', [ title, E('p', _('Rule %d of %d. Where it goes is set on the routing page.').format(pos, rules.length)) ]),
				E('button', { 'type': 'button', 'class': 'danger', 'click': del }, _('Delete rule'))
			]),
			E('div', { 'class': 'group' }, [
				xp.row(E('label', { 'for': 'f-name' }, _('Name')), null, name),
				xp.row(E('label', { 'for': 'f-enabled' }, _('Enabled')), null, on),
				xp.row(E('label', { 'for': 'f-network' }, _('Network')), null, net),
				xp.row(E('label', { 'for': 'f-block_quic' }, _('Block QUIC')), _('Drops UDP 443 for this rule when it goes to a node or balancer, so browsers fall back to HTTPS over TCP, which runs much faster through the tunnel.'), quic),
				xp.row(E('label', { 'for': 'f-mark' }, _('Packet mark')),
					[ _('Optional. Set on this rule\'s outgoing connections so nftables can pick them up; zapret2 queues '), E('span', { 'class': 'mono' }, '0x08000000'), '.', markErr ], mark)
			]),
			E('div', { 'class': 'group' }, [
				E('div', { 'class': 'row col' }, [
					E('label', { 'for': 'f-match', 'class': 'lbl' }, _('Matches, one per line')),
					E('span', { 'class': 'hint' }, _('Lines that start with # are comments. They and blank lines are kept and ignored.')),
					ta, check
				])
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Match syntax')),
				E('dl', { 'class': 'syntax' }, SYNTAX.reduce(function(a, s) { return a.concat(E('dt', s[0]), E('dd', _(s[1]))); }, []))
			])
		]);
	},

	showMark: function(input, out) {
		var e = xp.markError(input.value.trim());
		out.textContent = e || '';
		input.setAttribute('aria-invalid', e ? 'true' : 'false');
		return e;
	}
}, xp.saveFlow(function() {
	var f = this.fields;
	return !f ? [ _('this rule') ] : [ !f.name.value.trim() && _('name'), this.showMark(f.mark, f.markErr) && _('packet mark') ].filter(Boolean);
})));
