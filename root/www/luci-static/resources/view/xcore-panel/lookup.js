'use strict';
'require view';
'require uci';
'require dom';
'require rpc';
'require xcore-panel.common as xp';

var callLookup = rpc.declare({ object: 'xcore-panel', method: 'lookup', params: [ 'query' ] });

return view.extend({
	load: function() {
		xp.css();
		return uci.load('xcore-panel');
	},

	render: function() {
		var self = this;
		this.out = E('div', { 'aria-live': 'polite' });
		this.input = E('input', { 'type': 'text', 'class': 'grow', 'id': 'lookup-q', 'autocomplete': 'off', 'spellcheck': 'false', 'maxlength': '253',
			'aria-label': _('Domain or IP address'), 'placeholder': 'example.com, 192.0.2.1, 2001:db8::1' });
		this.btn = E('button', { 'type': 'submit', 'class': 'cbi-button-action' }, _('Look up'));
		var form = E('form', { 'class': 'row', 'submit': function(ev) { ev.preventDefault(); self.run(); } }, [ this.input, this.btn ]);
		this.empty();
		return xp.page([
			E('div', { 'class': 'group' }, form),
			this.out
		]);
	},

	empty: function() {
		dom.content(this.out, E('div', { 'class': 'group' }, E('div', { 'class': 'empty' }, [ E('h3', _('Nothing looked up yet')), E('p', _('Type a domain or an IP address above.')) ])));
	},

	run: function() {
		var self = this, q = this.input.value.trim();
		if (!q) return this.fail(_('Enter a domain or an IP address.'));
		this.btn.disabled = true;
		dom.content(this.out, E('div', { 'class': 'group' }, E('div', { 'class': 'empty' }, _('Looking up…'))));
		return callLookup(q).then(function(r) {
			if (!r || !r.ok) return self.fail((r && r.error) || _('Lookup failed.'));
			self.draw(r);
		}).catch(function(e) { self.fail(e.message || String(e)); }).then(function() { self.btn.disabled = false; });
	},

	fail: function(msg) {
		dom.content(this.out, E('div', { 'class': 'group' }, E('div', { 'class': 'empty', 'role': 'alert' }, [ E('h3', _('Cannot look this up')), E('p', msg) ])));
	},

	target: function(m) {
		var t = m.target;
		return t == 'direct' ? _('Direct') : t == 'block' ? _('Block') : m.target_name || t;
	},

	// What a geo hit says about the line that used it.
	via: function(h) {
		if (!h) return '';
		return h.cidr ? h.code + ' ' + h.cidr : h.type + ':' + h.value + (h.attrs && h.attrs.length ? ' @' + h.attrs.join(' @') : '');
	},

	hit: function(m, label) {
		var self = this, dep = m.depends ? (m.depends == 'protocol' ? _('also depends on port/protocol') : _('also depends on %s').format(m.depends)) : '';
		var hint = [ m.via ? _('Line %s, matched %s').format(m.line, self.via(m.via)) : _('Line %s').format(m.line), dep ].filter(Boolean).join('; ') + '.';
		return xp.row(label, hint, E('span', { 'class': 'mono' }, [ E('a', { 'href': xp.ruleUrl(m.rule) }, m.name), ' \u2192 ', self.target(m) ]));
	},

	geo: function(r) {
		var dm = r.kind == 'domain', file = dm ? 'geosite.dat' : 'geoip.dat';
		if (r.geo === false) return E('div', { 'class': 'group' }, [ E('h3', dm ? _('geosite') : _('geoip')), xp.row(_('%s not found').format(file), _('Update the geodata under Updates.'), '', true) ]);
		var rows = r.geo.map(function(h) {
			return dm ? xp.row(h.code, _('Matches the %s entry %s.').format(h.type, h.value) + (h.attrs.length ? ' ' + _('Attributes: %s.').format(h.attrs.map(function(a) { return '@' + a; }).join(' ')) : ''), E('span', { 'class': 'mono' }, 'geosite:' + h.code))
				: xp.row(h.code, _('Range %s.').format(h.cidr), E('span', { 'class': 'mono' }, 'geoip:' + h.code));
		});
		return E('div', { 'class': 'group' }, [ E('h3', dm ? _('geosite lists with this domain') : _('geoip lists with this address')) ].concat(rows.length ? rows : [ E('div', { 'class': 'empty' }, dm ? _('No geosite list contains this domain.') : _('No geoip list contains this address.')) ]));
	},

	draw: function(r) {
		var self = this, ru = r.rules, ap = ru.applied, groups = [];
		var main = ap ? this.hit(ap, _('First match')) : xp.row(_('Everything else'), _('No rule matches, so the default target applies.'), E('span', { 'class': 'mono' }, this.target(ru.fallback)));
		var more = ru.matches.filter(function(m) { return !ap || m.rule != ap.rule || m.line != ap.line; }).map(function(m) { return self.hit(m, _('Also matches')); });
		var rows = [ E('h3', _('Routing for %s').format(r.name)), main ].concat(more);
		if (ap) rows.push(xp.row(_('Everything else'), _('Used when no rule matches.'), E('span', { 'class': 'mono' }, this.target(ru.fallback))));
		if (r.kind == 'domain' && ru.skipped_ip)
			rows.push(E('p', { 'class': 'ghint' }, _('%d IP-based lines cannot match a domain without a DNS lookup.').format(ru.skipped_ip)));
		dom.content(this.out, [ E('div', { 'class': 'group' }, rows), this.geo(r) ]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
