'use strict';
'require view';
'require uci';
'require dom';
'require xcore-panel.common as xp';

function remoteError(v) {
	var m = /^([0-9]{1,3}(?:\.[0-9]{1,3}){3})(?::([0-9]{1,5}))?$/.exec(v),
	    ok = m && m[1].split('.').every(function(o) { return +o <= 255; }) && (m[2] == null || (+m[2] >= 1 && +m[2] <= 65535));
	return v == '' || ok ? null : _('Leave empty, or use an IPv4 address with an optional port, for example 8.8.8.8.');
}

function secsError(lo, hi) {
	return function(v) { return /^[0-9]+$/.test(v) && +v >= lo && +v <= hi ? null : _('Use a number of seconds from %d to %d.').format(lo, hi); };
}

function limitError(v) {
	return /^[0-9]+$/.test(v) && +v >= 100 && +v <= 512 ? null : _('The limit must be a number from 100 to 512 MB.');
}

return view.extend(Object.assign({
	load: function() {
		xp.css();
		return uci.load('xcore-panel');
	},

	render: function() {
		var self = this, root;
		this.checks = [];

		// Switch row; the label is the control's name.
		var swRow = function(o, def, label, hint, warn, ask) {
			return xp.row(E('label', { 'for': 'f-' + o }, warn ? [ E('span', { 'aria-hidden': 'true' }, '\u26A0\uFE0F'), ' ', label ] : label), hint, xp.sw('main', o, def, { 'id': 'f-' + o }, null, ask || (warn ? function(on) {
				return { title: on ? _('Turn on %s?').format(label) : _('Turn off %s?').format(label), text: hint, label: on ? _('Turn on') : _('Turn off') };
			} : null)), warn);
		};
		var mode = E('select', { 'id': 'f-mode', 'change': function(ev) { uci.set('xcore-panel', 'main', 'mode', ev.target.value); } },
			[ [ 'rule', _('Rule traffic only') ], [ 'all', _('All traffic') ] ].map(function(o) { return E('option', { 'value': o[0] }, o[1]); }));
		mode.value = xp.opt('mode', 'rule') == 'all' ? 'all' : 'rule';

		var text = function(o, def, fn, attrs) {
			var f = xp.field('main', o, fn, Object.assign({ 'id': 'f-' + o, 'value': xp.opt(o, def) }, attrs || {}));
			self.checks.push([ o, f.el, f.chk ]);
			return [ f.el, f.err ];
		};

		var guard = xp.sw('main', 'mem_guard', '1', { 'id': 'f-mem_guard' }), limit = text('mem_limit', '300', limitError, { 'type': 'number', 'min': '100', 'max': '512', 'step': '1' });
		guard.addEventListener('change', function() {
			limit[0].disabled = !guard.checked;
			limit[0].setAttribute('aria-invalid', 'false');
			limit[1].textContent = '';
		});
		limit[0].disabled = !guard.checked;
		var soft = E('span');
		var softText = function() { soft.textContent = limitError(limit[0].value.trim()) ? '' : _('The garbage collector works harder from %d MB (GOMEMLIMIT).').format(Math.floor(+limit[0].value.trim() * 3 / 4)); };
		limit[0].addEventListener('input', softText);
		softText();
		var num = function(o, def, lo, hi) { return text(o, def, secsError(lo, hi), { 'type': 'number', 'min': String(lo), 'max': String(hi), 'step': '1' }); };

		root = xp.page([
			E('div', { 'class': 'group' }, [
				E('h3', _('Service')),
				swRow('enabled', '1', _('Enable xcore-panel'), _('Start with the router and apply the routing rules.'), false, function(on) {
					return on ? null : { title: _('Turn off xcore-panel?'), text: _('Routing stops after Save & Apply.'), label: _('Turn off') };
				}),
				xp.row(E('label', { 'for': 'f-mode' }, _('Mode')), _('Rule traffic only sends just the matched flows through xray-core. All traffic also routes clients that use their own DNS by name, but sends every flow through xray-core.'), mode),
				swRow('killswitch', '1', _('Kill switch'), _('While the service is on and xray-core is not running, LAN traffic to the internet is dropped. Turn it off to keep the internet up when the core fails.'), true),
				swRow('fakedns', '1', _('FakeDNS'), _('When off, domain rules work only in the mode "All traffic".'), true),
				swRow('force_dns', '1', _('Block other DNS'), _('Drops DNS over TLS and QUIC (port 853) and known DNS over HTTPS servers, so clients use the router. Apps that only allow their own encrypted DNS stop resolving.'), true),
				xp.row(E('label', { 'for': 'f-remote_dns' }, _('DNS for proxied names')), _('Empty: the VPN server resolves proxied names itself. An address such as 8.8.8.8: the router asks it over UDP through the same tunnel and sends the server an IP.'), E('div', text('remote_dns', '', remoteError)))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Memory guard')),
				xp.row(E('label', { 'for': 'f-mem_guard' }, _('Memory leak protection')), _('Makes Go free memory harder at 75% of the limit, and restarts xray-core above the limit. Checked every minute.'), guard),
				xp.row(E('label', { 'for': 'f-mem_limit' }, _('Limit, MB')), soft, E('div', limit))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('xray-core knobs')),
				xp.row(E('label', { 'for': 'f-handshake' }, _('Handshake timeout, s')), _('Drops connections that do not finish setting up. xray-core default: 60.'), E('div', num('handshake', '15', 4, 60))),
				xp.row(E('label', { 'for': 'f-conn_idle' }, _('Idle timeout, s')), _('Closes connections that carry no data, which frees their memory. xray-core default: 300.'), E('div', num('conn_idle', '120', 30, 600)))
			]),
			E('div', { 'class': 'group' }, [
				E('h3', _('Logging')),
				swRow('log_core', '0', _('Core log'), _('Warnings and errors from xray-core.')),
				swRow('log_access', '0', _('Access log'), _('One line per connection.')),
				swRow('log_dns', '0', _('DNS log'), _('One line per DNS query.'))
			])
		]);
		this.root = root;
		return root;
	}
}, xp.saveFlow(function(quiet) {
	var bad = this.checks.filter(function(c) { return c[2](); });
	if (bad.length && !quiet) bad[0][1].focus();
	return bad.map(function(c) { return c[0]; });
})));
