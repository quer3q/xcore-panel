'use strict';
'require view';
'require dom';
'require xcore-panel.common as xp';

return view.extend({
	load: function() {
		xp.css();
		return xp.log(200).catch(function(e) { return e; });
	},

	render: function(lines) {
		var self = this, out = E('pre', { 'class': 'log', 'tabindex': '0', 'aria-label': _('Log') });

		this.show = function(lines) {
			if (lines instanceof Error)
				return dom.content(out, E('span', { 'class': 'bad' }, _('Could not read the log: %s').format(lines.message)));
			// Keep the reader's place unless they sit at the bottom.
			var end = out.scrollTop + out.clientHeight >= out.scrollHeight - 4;
			dom.content(out, lines.length ? lines.join('\n') : _('Nothing logged since the last restart.'));
			if (end) out.scrollTop = out.scrollHeight;
		};
		xp.every(function() { return xp.log(200).then(self.show, self.show); });

		var node = xp.page([
			E('div', { 'class': 'group' }, out)
		]);
		this.show(lines);
		out.scrollTop = out.scrollHeight;
		return node;
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
