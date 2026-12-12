'use strict';
'require baseclass';
'require rpc';
'require ui';
'require uci';
'require poll';
'require dom';

var callStatus = rpc.declare({ object: 'xcore-panel', method: 'status' });
var callService = rpc.declare({ object: 'xcore-panel', method: 'service', params: [ 'action' ] });
var callUpdate = rpc.declare({ object: 'xcore-panel', method: 'update', params: [ 'what', 'arg' ] });
var callCheck = rpc.declare({ object: 'xcore-panel', method: 'check', params: [ 'matches' ], expect: { results: [] } });
var callZapret = rpc.declare({ object: 'xcore-panel', method: 'zapret' });
var callLog = rpc.declare({ object: 'xcore-panel', method: 'log', params: [ 'lines' ], expect: { lines: [] } });

var URL_RE = /^https?:\/\/\S+$/;
var watchers = [];
var seenRun = false; // a job ran while this page was open

function notify(msg) { ui.addNotification(null, E('p', msg)); }

// Stages edits into LuCI's Unsaved Changes: at once, but typing waits 400 ms. Saves never overlap.
var timer = null, saving = false, again = false;
function stage() {
	clearTimeout(timer);
	timer = null;
	if (saving) { again = true; return; }
	saving = true;
	uci.save().catch(function(e) { notify(_('Could not stage changes: %s').format(e.message || e)); }).then(function() {
		saving = false;
		if (again) { again = false; stage(); }
	});
}
function stageSoon(ev) {
	clearTimeout(timer);
	if (ev.type == 'input' && ev.target.type != 'checkbox') timer = setTimeout(stage, 400);
	else stage();
}
window.addEventListener('beforeunload', function(ev) { if (timer) ev.preventDefault(); });

// Option of a section with a default for unset or empty.
function get(sec, o, def) {
	var v = uci.get('xcore-panel', sec, o);
	return v == null || v == '' ? def : v;
}

// LuCI always writes data-darkmode on <html>: "true"/"false" when forced, else its own script sets it from the browser and follows changes. The fallback covers other themes.
function theme() {
	var d = document.documentElement.dataset.darkmode;
	return d == 'true' || (d != 'false' && matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'light';
}

function age(s) {
	return s >= 3600 ? '%d h %d min'.format(Math.floor(s / 3600), Math.floor(s % 3600 / 60)) : '%d min'.format(Math.floor(s / 60));
}

function mb(kb) { return '%d MB'.format(Math.round(kb / 1024)); }
function bytes(n) { return n >= 1073741824 ? '%.2f GB'.format(n / 1073741824) : '%d MB'.format(Math.round(n / 1048576)); }

function uptime(s) {
	var d = new Date(Date.now() - s * 1000);
	return '%02d:%02d, %s'.format(d.getHours(), d.getMinutes(), age(s));
}

// Calls fn every 5 s; skips while the tab is hidden.
function every(fn) { poll.add(function() { return document.hidden ? null : fn(); }, 5); }

return baseclass.extend({
	status: callStatus,
	update: callUpdate,
	check: callCheck,
	log: callLog,
	zapret: callZapret,
	notify: notify,
	stage: stage,
	opt: function(o, def) { return get('main', o, def == null ? '' : def); },
	every: every,
	age: age,
	mb: mb,
	date: function(t) { return new Date(t * 1000).toLocaleString(undefined, { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' }); },
	rid: function(p) { return p + Math.random().toString(16).slice(2, 10); },
	urlError: function(v) { return URL_RE.test((v || '').trim()) ? null : _('Use an http:// or https:// link.'); },
	nameError: function(v) { return (v || '').trim() ? null : _('Enter a name.'); },
	isMatch: function(m) { return m.trim() && m.trim()[0] != '#'; },
	markNum: function(v) { return parseInt(v || '0', 16); },

	// Loads xp.css once.
	css: function() {
		if (!document.querySelector('link[data-xcore-panel]'))
			// ?v= changes with each package (build.sh fills it), so an upgrade skips the cached copy
			document.head.appendChild(E('link', { rel: 'stylesheet', href: L.resource('xcore-panel/xcore-panel.css') + '?v=@VERSION@', 'data-xcore-panel': '1' }));
	},

	ruleUrl: function(sid) { return L.url('admin/services/xcore-panel/rule', sid); },
	aclUrl: function(sid) { return L.url('admin/services/xcore-panel/acl', sid); },

	// Job banner from status.job: state in bold, then the message. Returns an element, or '' without a job.
	// A success shows only if this page saw the job run; failures stay until rpcd drops them (24 h).
	jobText: function(j) {
		if (!j || !j.state) return '';
		var run = j.state == 'running', ok = j.state == 'ok', w = (j.what || '').split(' ');
		if (run) seenRun = true;
		else if (ok && !seenRun) return '';
		// update.uc's arguments: sub [sid], geo, xray check|auto|install <tag>
		var what = w[0] == 'sub' ? _('Updating subscriptions') : w[0] == 'geo' ? _('Updating geodata')
			: w[1] == 'check' ? _('Checking for xray-core updates') : w[0] == 'xray' ? _('Updating xray-core') : j.what || '';
		return E('p', { 'class': 'job ' + (run ? 'running' : ok ? 'ok' : 'bad') }, [
			E('span', { 'class': 'job-state' }, [ run ? E('span', { 'class': 'spin', 'aria-hidden': 'true' }) : '', run ? _('Running') : ok ? _('Done') : _('Failed') ]),
			E('span', { 'class': 'job-msg' }, [ run ? what : j.msg || what ])
		]);
	},

	// Calls fn(status) on the view's single 5 s status poll.
	watch: function(fn) {
		watchers.push(fn);
		if (watchers.length == 1)
			every(function() { return callStatus().then(function(s) { watchers.forEach(function(f) { f(s); }); }); });
	},

	// Starts an update job; onStarted gets the job to show until the next poll.
	startJob: function(what, arg, onStarted) {
		return callUpdate(what, arg || '').then(function(r) {
			if (!r.started) return notify(r.msg);
			onStarted({ state: 'running', what: what + (arg ? ' ' + arg : '') });
		}).catch(function(e) { notify(e.message); });
	},

	// Confirm modal; fn runs after the click. Arrays make LuCI add text nodes: names can come from subscriptions.
	confirm: function(title, text, label, fn, danger) {
		ui.showModal([ '\u26A0\uFE0F ' + title ], [
			E('p', [ text ]),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn cbi-button', 'click': ui.hideModal }, _('Cancel')), ' ',
				E('button', { 'class': 'btn cbi-button ' + (danger ? 'cbi-button-negative' : 'cbi-button-action'), 'click': ui.createHandlerFn(this, function() { ui.hideModal(); return fn(); }) }, label)
			])
		]);
	},

	// Delete modal; fn runs after the click.
	confirmDelete: function(title, text, fn) {
		this.confirm(title, text, _('Delete'), function() { var r = fn(); stage(); return r; }, true);
	},

	// handleSave, handleSaveApply and handleReset. validate() returns the names to fix; after() runs once saved before apply.
	saveFlow: function(validate, after) {
		return {
			handleSave: function() {
				var bad = validate.call(this);
				if (bad.length) { notify(_('Fix these before saving: %s.').format(bad.join(', '))); return Promise.resolve(false); }
				return uci.save().then(function() { return true; });
			},
			handleSaveApply: function(ev, mode) {
				var self = this;
				return this.handleSave(ev).then(function(ok) { if (ok) { if (after) after.call(self); ui.changes.apply(mode == '0'); } });
			},
			handleReset: null
		};
	},

	// Text input bound to an option of sec, with its error line. Returns { el, err, chk, root }.
	field: function(sec, opt, check, attrs, after) {
		var err = E('span', { 'class': 'field-err', 'role': 'alert' }),
		    el = E('input', Object.assign({ 'type': 'text', 'autocomplete': 'off', 'value': uci.get('xcore-panel', sec, opt) || '' }, attrs || {})),
		    chk = function() {
			var e = el.disabled ? null : check(el.value.trim());
			el.setAttribute('aria-invalid', e ? 'true' : 'false');
			err.textContent = e || '';
			return e;
		};
		el.addEventListener('input', function() { if (!chk()) uci.set('xcore-panel', sec, opt, el.value.trim() || null); if (after) after(); });
		return { el: el, err: err, chk: chk, root: E('div', { 'class': 'stack' }, [ el, err ]) };
	},

	// Switch bound to a 0/1 option; unset reads as def. ask(on) may return {title,text,label} to confirm the flip first.
	sw: function(sec, opt, def, attrs, after, ask) {
		var self = this, el = E('input', Object.assign({ 'type': 'checkbox', 'change': function(ev) {
			var on = el.checked, q = ask && ask(on), set = function() {
				el.checked = on;
				uci.set('xcore-panel', sec, opt, on ? '1' : '0');
				if (after) after(on);
				if (q) stage();
			};
			if (!q) return set();
			el.checked = !on; // back to the old state until confirmed
			self.confirm(q.title, q.text, q.label, set, true);
		} }, attrs || {}));
		el.checked = get(sec, opt, def) != '0';
		return el;
	},

	// Status header group: State, Up since, Memory, Core, Stop/Restart. Follows the shared poll.
	header: function(st) {
		var state = E('span'), up = E('dd'), mem = E('dd'), core = E('dd'), running = false, toggle, restart, me = this;
		var tdt = E('dt'), bdn = E('i'), bup = E('i'), bar = E('div', { 'class': 'ratio', 'role': 'img' }, [ bdn, bup ]),
			rx = E('span'), tx = E('span'),
			sub = E('dd', { 'class': 'sub' }, [
				E('span', { 'class': 'dn' }, [ E('span', { 'aria-hidden': 'true' }, [ '↓ ' ]), rx ]), ' ',
				E('span', { 'class': 'up' }, [ E('span', { 'aria-hidden': 'true' }, [ '↑ ' ]), tx ])
			]);

		var act = function(btn, action) {
			btn.disabled = true;
			btn.setAttribute('aria-busy', 'true');
			return callService(action).then(function(r) {
				if (!r.ok) notify(_('Could not %s the core: %s').format(action, r.msg || ''));
				return callStatus().then(fill);
			}).catch(function(e) {
				notify(e.message);
			}).finally(function() {
				btn.disabled = false;
				btn.removeAttribute('aria-busy');
			});
		};

		toggle = E('button', { 'type': 'button', 'click': function() {
			if (!running) return act(toggle, 'start');
			me.confirm(_('Stop xray-core?'), _('Proxied sites stop working. With the kill switch on, the LAN has no internet until you start it again.'), _('Stop'), function() { return act(toggle, 'stop'); }, true);
		} });
		restart = E('button', { 'type': 'button', 'click': function() {
			me.confirm(_('Restart xray-core?'), _('Open connections drop for a few seconds.'), _('Restart'), function() { return act(restart, 'restart'); });
		} }, _('Restart'));

		function fill(s) {
			running = !!s.running;
			state.className = 'pill' + (running ? '' : ' off');
			state.textContent = running ? _('Running') : _('Stopped');
			up.textContent = running && s.uptime_s != null ? uptime(s.uptime_s) : '-';
			mem.textContent = s.rss_kb != null ? mb(s.rss_kb) : '-';
			var t = running && s.traffic, sum = t ? t.up + t.down : 0, pd = sum ? Math.round(t.down * 100 / sum) : 0;
			tdt.textContent = t ? _('Traffic %s').format(bytes(sum)) : _('Traffic');
			bdn.style.flexGrow = t ? t.down : 0;
			bup.style.flexGrow = t ? t.up : 0;
			bar.setAttribute('aria-label', sum ? _('Download %d percent, upload %d percent').format(pd, 100 - pd) : _('No traffic'));
			rx.textContent = t ? bytes(t.down) : '-';
			tx.textContent = t ? bytes(t.up) : '-';
			core.textContent = s.xray && s.xray.version || '-';
			toggle.textContent = running ? _('Stop') : _('Start');
			toggle.className = running ? 'danger' : 'primary';
			restart.className = running ? 'primary' : '';
		}
		fill(st);
		this.watch(fill);

		return E('div', { 'class': 'group' }, E('div', { 'class': 'status' }, [
			E('dl', { 'class': 'stats', 'aria-label': _('Service status') }, [
				E('div', { 'class': 'state', 'role': 'status', 'aria-label': _('State') }, [ state ]),
				E('div', [ E('dt', _('Up since')), up ]),
				E('div', [ E('dt', _('Memory')), mem ]),
				E('div', { 'class': 'traffic', 'title': _('Through nodes and balancers since the core started') }, [ tdt, E('dd', [ bar ]), sub ]),
				E('div', [ E('dt', _('Core')), core ])
			]),
			E('div', { 'class': 'btns' }, [ toggle, restart ])
		]));
	},

	// Root element. Edits inside are staged. The theme follows LuCI, then the browser.
	page: function(children) {
		var root = E('div', { 'class': 'xcore-panel', 'data-theme': this.theme() }, children), mq = matchMedia('(prefers-color-scheme: dark)');
		[ 'input', 'change', 'click' ].forEach(function(e) { root.addEventListener(e, stageSoon); });
		mq.addEventListener('change', function() { root.setAttribute('data-theme', theme()); });
		return root;
	},

	theme: theme,

	// Mixin for list views of one section type (this.type) with a grip column: needs this.body, this.live, this.held, draw().
	reorder: {
		// Moves a rule before or after another one, then redraws with focus on its grip.
		move: function(sid, other, after) {
			uci.move('xcore-panel', sid, other, after);
			this.draw();
			this.body.querySelector('button.handle[data-sid="%s"]'.format(sid))?.focus();
		},

		ruleName: function(sid) { return uci.get('xcore-panel', sid, 'name') || sid; },
		rank: function(sid) { return uci.sections('xcore-panel', this.type).map(function(r) { return r['.name']; }).indexOf(sid) + 1; },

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
				stage();
				self.live.textContent = _('%s is now number %d').format(self.ruleName(sid), self.rank(sid));
			});
			tbody.addEventListener('dragend', function() { drag = null; clear(); tbody.querySelectorAll('tr[draggable]').forEach(function(r) { r.draggable = false; r.classList.remove('dragging'); }); });
			tbody.addEventListener('mouseup', function() { if (!drag) tbody.querySelectorAll('tr[draggable]').forEach(function(r) { r.draggable = false; }); });
		},

		// Keyboard on a grip: Space or Enter picks up and drops, arrows move, Escape puts it back. A drop that changed the order is staged.
		keys: function(ev) {
			var h = ev.target.closest('button.handle');
			if (!h) return;
			var self = this, sid = h.dataset.sid, rules = uci.sections('xcore-panel', this.type), ids = rules.map(function(r) { return r['.name']; }), i = ids.indexOf(sid), name = this.ruleName(sid);
			// Space also clicks on keyup; swallow it so the click does not stage.
			if (ev.type == 'keyup') { if (ev.key == ' ') ev.preventDefault(); return; }
			var redraw = function() { self.draw(); self.body.querySelector('button.handle[data-sid="%s"]'.format(sid))?.focus(); };
			if (ev.key == ' ' || ev.key == 'Enter') {
				ev.preventDefault();
				if (this.held && this.held.sid == sid) {
					var moved = this.held.from != i;
					this.held = null;
					redraw();
					if (moved) stage();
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
		}
	},

	// Valid packet mark: empty, or hex that stays clear of the tproxy mark. Returns an error text or null.
	markError: function(v) {
		if (!v) return null;
		if (!/^0x[0-9a-fA-F]{1,8}$/.test(v)) return _('Use hex, for example 0x08000000.');
		var tm = this.markNum(uci.get('xcore-panel', 'main', 'tproxy_mark'));
		return (this.markNum(v) & tm) ? _('This mark overlaps the tproxy mark %s.').format(uci.get('xcore-panel', 'main', 'tproxy_mark')) : null;
	},

	// Row: label and hint on the left, control on the right.
	row: function(label, hint, ctl, warn) {
		return E('div', { 'class': 'row' }, [
			E('div', { 'class': 'grow' }, [ E('span', { 'class': 'lbl' }, label), hint ? E('span', { 'class': 'hint' + (warn ? ' warn' : '') }, hint) : '' ]),
			ctl
		]);
	},

	// Cron field list: [ min, max ] per field. Returns an error for a bad field, else null.
	cronField: function(i, f) {
		var r = [ [ 0, 59 ], [ 0, 23 ], [ 1, 31 ], [ 1, 12 ], [ 0, 7 ] ][i];
		return f.split(',').every(function(p) {
			var m = /^(\*|(\d+)(-(\d+))?)(\/(\d+))?$/.exec(p);
			if (!m) return false;
			var lo = m[2] != null ? +m[2] : r[0], hi = m[4] != null ? +m[4] : m[2] != null && m[5] == null ? lo : r[1];
			return lo >= r[0] && hi <= r[1] && lo <= hi && (m[6] == null || +m[6] > 0);
		});
	},

	// True for five valid cron fields.
	cronValid: function(v) {
		var f = (v || '').trim().split(/\s+/), self = this;
		return f.length == 5 && f.every(function(x, i) { return self.cronField(i, x); });
	},

	// Plain-language line for a cron string. shortcut: simple shapes only, anything else reads "Custom schedule".
	cronText: function(v) {
		v = (v || '').trim();
		if (!v) return _('Off');
		if (!this.cronValid(v)) return _('Not a valid schedule');
		var f = v.split(/\s+/);
		var at = /^\d+$/.test(f[0]) && /^\d+$/.test(f[1]) ? '%02d:%02d'.format(+f[1], +f[0]) : null,
		    days = [ _('Sundays'), _('Mondays'), _('Tuesdays'), _('Wednesdays'), _('Thursdays'), _('Fridays'), _('Saturdays'), _('Sundays') ];
		if (f[2] == '*' && f[3] == '*' && at) {
			if (f[4] == '*') return _('Every day at %s').format(at);
			if (/^\d$/.test(f[4])) return _('%s at %s').format(days[+f[4]], at);
		}
		if (f.slice(1).join(' ') == '* * * *' && /^\*\/\d+$/.test(f[0])) return _('Every %d minutes').format(+f[0].slice(2));
		if (/^\d+$/.test(f[0]) && /^\*\/\d+$/.test(f[1]) && f.slice(2).join(' ') == '* * *') return _('Every %d hours at minute %d').format(+f[1].slice(2), +f[0]);
		return _('Custom schedule');
	},

	// Cron input: fields coloured, invalid ones marked, plain-language line below. Returns the element.
	cronInput: function(value, onchange, id, ph, label) {
		var self = this, hl = E('div', { 'class': 'hl', 'aria-hidden': 'true' }), text = E('span', { 'class': 'cron-text', 'id': id ? id + '-text' : null }),
		    input = E('input', { 'type': 'text', 'id': id || null, 'autocomplete': 'off', 'spellcheck': 'false', 'aria-label': label || _('Schedule'), 'aria-describedby': id ? id + '-text' : null, 'placeholder': ph || '0 4 * * 0', 'value': value || '' });
		function paint() {
			var i = -1;
			dom.content(hl, input.value.split(/(\s+)/).map(function(t) {
				if (!t || /^\s+$/.test(t)) return t;
				i++;
				return E('span', { 'class': i > 4 || !self.cronField(i, t) ? 'x' : 'f' + i }, t);
			}));
			text.textContent = input.disabled ? _('Off') : self.cronText(input.value);
			input.setAttribute('aria-invalid', self.cronError(input.value) ? 'true' : 'false');
		}
		input.addEventListener('input', function() { paint(); if (onchange) onchange(input.value.trim()); });
		input.repaint = paint;
		paint();
		return E('div', { 'class': 'cron' }, [ E('div', { 'class': 'cron-box' }, [ hl, input ]), text ]);
	},

	// Error text for a cron string, or null when empty or valid.
	cronError: function(v) {
		v = (v || '').trim();
		return !v || this.cronValid(v) ? null : _('Use five fields: minute hour day month weekday.');
	},

	// <optgroup>s of nodes by subscription; mk(node, label) builds an option. Needs uci 'xcore-panel' loaded.
	nodeGroups: function(mk) {
		var subs = {}, groups = {}, order = [];
		uci.sections('xcore-panel', 'subscription').forEach(function(s) { subs[s['.name']] = s.name || s['.name']; });
		uci.sections('xcore-panel', 'node').forEach(function(n) {
			var g = n.subscription || '';
			if (!groups[g]) { groups[g] = []; order.push(g); }
			groups[g].push(mk(n, (n.name || n['.name']) + (n.stale == '1' ? _(' (stale)') : '')));
		});
		return order.map(function(g) { return E('optgroup', { 'label': g ? subs[g] || g : _('Single nodes') }, groups[g]); });
	},

	// <select> of Direct, Block, balancers and nodes grouped by subscription. Needs uci 'xcore-panel' loaded.
	targetSelect: function(sel, attrs) {
		var opt = function(v, t) { return E('option', { 'value': v }, t); },
		    known = [ 'direct', 'block' ],
		    items = [ opt('direct', _('Direct')), opt('block', _('Block')) ],
		    bals = uci.sections('xcore-panel', 'balancer');

		if (bals.length) {
			bals.forEach(function(b) { known.push('balancer:' + b['.name']); });
			items.push(E('optgroup', { 'label': _('Balancers') }, bals.map(function(b) { return opt('balancer:' + b['.name'], b.name || b['.name']); })));
		}
		uci.sections('xcore-panel', 'node').forEach(function(n) { known.push('node:' + n['.name']); });
		items = items.concat(this.nodeGroups(function(n, label) { return opt('node:' + n['.name'], label); }));
		if (sel && known.indexOf(sel) < 0) items.push(opt(sel, _('Missing: %s').format(sel)));

		var s = E('select', attrs || {}, items);
		s.value = sel || 'direct';
		return s;
	}
});
