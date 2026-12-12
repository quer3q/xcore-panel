// Logs in to the container's LuCI, screenshots the pages, fails on any console error.
import puppeteer from '/opt/homebrew/lib/node_modules/md-to-pdf/node_modules/puppeteer-core/lib/esm/puppeteer/puppeteer-core.js';
import { mkdirSync } from 'node:fs';
import { execSync } from 'node:child_process';

const base = 'http://localhost:8080/cgi-bin/luci';
const out = new URL('../.cache/ui/', import.meta.url).pathname;
mkdirSync(out, { recursive: true });

const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
const page = await browser.newPage();
await page.setViewport({ width: 1440, height: 900 });
const errors = [];
// Listeners start after login: the login page itself raises 403 and RPC errors.
const listen = () => {
	page.on('console', m => { if (m.type() === 'error') errors.push(`console: ${m.text()}`); });
	page.on('pageerror', e => errors.push(`pageerror: ${e.message}`));
	page.on('requestfailed', r => errors.push(`request failed: ${r.url()}`));
	page.on('response', r => { if (r.status() >= 400 && !r.url().endsWith('/')) errors.push(`${r.status()} ${r.url()}`); });
};

async function shot(path, name, ready, act) {
	await page.goto(`${base}/${path}`, { waitUntil: 'networkidle0' });
	await page.waitForSelector(ready, { timeout: 15000 });
	if (act) await act();
	await new Promise(r => setTimeout(r, 1000)); // let the debounced check land
	await page.screenshot({ path: `${out}${name}.png`, fullPage: true });
	console.log(`${out}${name}.png`);
}

try {
	await page.goto(`${base}/`, { waitUntil: 'networkidle0' });
	// The form comes with user root filled in; the password stays empty.
	await page.waitForSelector('.modal.login button');
	await Promise.all([ page.waitForNavigation({ waitUntil: 'networkidle0' }), page.click('.modal.login button') ]);
	listen();
	const themeOf = () => page.$eval('.xcore-panel', e => e.dataset.theme);
	// LuCI's auto mode follows the browser; the panel follows LuCI's data-darkmode.
	const scheme = async v => { await page.emulateMediaFeatures([ { name: 'prefers-color-scheme', value: v } ]); await page.reload({ waitUntil: 'networkidle0' }); };
	const light = async () => { await scheme('light'); await page.waitForSelector('.xcore-panel'); if (await themeOf() !== 'light') errors.push('panel not light in light mode'); };
	await scheme('dark');
	await shot('admin/services/xcore-panel/routing', 'routing', '.xcore-panel tbody tr');
	await shot('admin/services/xcore-panel/routing', 'routing-light', '.xcore-panel tbody tr', light);
	await scheme('dark');
	await page.setViewport({ width: 375, height: 800 });
	await shot('admin/services/xcore-panel/routing', 'routing-375', '.xcore-panel tbody tr');
	if (await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)) errors.push('routing overflows sideways at 375 px');
	await page.setViewport({ width: 1440, height: 900 });
	await shot('admin/services/xcore-panel/rule/tg', 'rule', '.xcore-panel .check li');
	await shot('admin/services/xcore-panel/settings', 'settings', '.xcore-panel #f-mem_limit');
	await shot('admin/services/xcore-panel/settings', 'settings-light', '.xcore-panel #f-mem_limit', light);
	// The panel follows a live change of the browser's scheme.
	await page.emulateMediaFeatures([ { name: 'prefers-color-scheme', value: 'dark' } ]);
	await page.waitForFunction(() => document.querySelector('.xcore-panel').dataset.theme == 'dark', { timeout: 5000 }).catch(() => errors.push('theme did not follow a live scheme change'));
	// Expand the first subscription's nodes.
	await shot('admin/services/xcore-panel/subscriptions', 'subscriptions', '.xcore-panel .group .row', () => page.evaluate(() => [...document.querySelectorAll('.xcore-panel button')].find(b => b.textContent == 'Nodes').click()));
	await shot('admin/services/xcore-panel/balancers', 'balancers', '.xcore-panel .group .row');
	await shot('admin/services/xcore-panel/balancers', 'balancers-edit', '.xcore-panel .group .row', () => page.evaluate(() => {
		[...document.querySelectorAll('.xcore-panel button')].find(b => b.textContent == 'Edit').click();
		const s = document.querySelector('#b-strategy-b1'); s.value = 'leastLoad'; s.dispatchEvent(new Event('change'));
	}));
	await shot('admin/services/xcore-panel/updates', 'updates', '.xcore-panel .cron');
	const ask = q => async () => { await page.type('#lookup-q', q); await page.keyboard.press('Enter'); await page.waitForSelector('.xcore-panel [aria-live] .group .row', { timeout: 20000 }); };
	await shot('admin/services/xcore-panel/lookup', 'lookup-empty', '.xcore-panel .empty');
	await shot('admin/services/xcore-panel/lookup', 'lookup', '#lookup-q', ask('www.telegram.org'));
	await shot('admin/services/xcore-panel/lookup', 'lookup-ip', '#lookup-q', ask('149.154.167.99'));
	await shot('admin/services/xcore-panel/zapret', 'zapret-empty', '.xcore-panel .empty');
	// A fake zapret2: init script, config with the mark, a process named nfqws2.
	execSync(`docker exec xcore-panel-ui sh -c 'mkdir -p /etc/zapret2; echo FILTER_MARK=0x08000000 > /etc/zapret2/config; printf "#!/bin/sh\\n" > /etc/init.d/zapret2; chmod +x /etc/init.d/zapret2; printf "#!/bin/sh\\nsleep 100000\\n" > /tmp/nfqws2; chmod +x /tmp/nfqws2; (/tmp/nfqws2 >/dev/null 2>&1 &)'`);
	await shot('admin/services/xcore-panel/zapret', 'zapret', '.xcore-panel .pill');
	await shot('admin/services/xcore-panel/log', 'log', '.xcore-panel pre.log');
	// Routing order: keyboard and drag both stage a change.
	const staged = () => page.evaluate(() => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0]);
	const order = () => page.$$eval('.xcore-panel tbody tr[data-sid]', rs => rs.map(r => r.dataset.sid).join());
	const grip = n => `.xcore-panel tbody tr:nth-child(${n}) button.handle`;
	await page.goto(`${base}/admin/services/xcore-panel/routing`, { waitUntil: 'networkidle0' });
	await page.waitForSelector(grip(1));
	const o0 = await order(), n0 = await staged();
	await page.focus(grip(1));
	await page.keyboard.press('Space');
	await page.keyboard.press('ArrowDown');
	await page.keyboard.press('Space');
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, n0).catch(() => errors.push('keyboard move did not stage'));
	const o1 = await order();
	if (o1 === o0) errors.push('keyboard move did not change the order');
	if (await page.evaluate(() => document.activeElement.className) !== 'handle') errors.push('focus left the grip after a keyboard move');
	await page.screenshot({ path: `${out}routing-moved.png` });
	// Escape puts a held row back and stages nothing more.
	const n1 = await staged();
	await page.keyboard.press('Space');
	await page.keyboard.press('ArrowDown');
	await page.keyboard.press('Escape');
	if (await order() !== o1 || await staged() !== n1) errors.push('Escape did not restore the order');
	// Drag the second row's grip onto the lower half of the fourth row.
	await page.setDragInterception(true);
	const c = sel => page.$eval(sel, e => { const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2, h: r.height }; });
	const from = await c(grip(2)), to = await c('.xcore-panel tbody tr:nth-child(4)');
	const n2 = await staged();
	await page.mouse.dragAndDrop({ x: from.x, y: from.y }, { x: to.x, y: to.y + to.h / 4 });
	await page.setDragInterception(false);
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, n2).catch(() => errors.push('drag did not stage'));
	if (await order() === o1) errors.push('drag did not change the order');
	// ACL: list, edit, narrow screen; bad source rejected, valid one and reorder stage.
	await shot('admin/services/xcore-panel/acl', 'acl', '.xcore-panel tbody tr[data-sid]');
	await page.setViewport({ width: 375, height: 800 });
	await shot('admin/services/xcore-panel/acl', 'acl-375', '.xcore-panel tbody tr[data-sid]');
	if (await page.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)) errors.push('acl overflows sideways at 375 px');
	await page.setViewport({ width: 1440, height: 900 });
	await shot('admin/services/xcore-panel/acl/a1', 'acl-edit', '#f-src');
	const sources = () => page.$$eval('#devs .row .grow .lbl.mono, #devs .row .grow .hint.mono', e => e.length);
	const m0 = await sources(), a0 = await staged();
	await page.type('#f-src', '192.0.2.300');
	await page.click('#add-src');
	if (!(await page.$eval('#f-src', e => e.getAttribute('aria-invalid') == 'true')) || await sources() != m0 || await staged() != a0) errors.push('bad ACL source not rejected');
	await page.screenshot({ path: `${out}acl-edit-error.png`, fullPage: true });
	await page.$eval('#f-src', e => { e.value = ''; });
	await page.type('#f-src', '192.0.2.40');
	await page.click('#add-src');
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, a0).catch(() => errors.push('ACL source add did not stage'));
	if (await sources() <= m0) errors.push('ACL source not listed');
	await page.goto(`${base}/admin/services/xcore-panel/acl`, { waitUntil: 'networkidle0' });
	await page.waitForSelector(grip(1));
	const ao = () => page.$$eval('.xcore-panel tbody tr[data-sid]', rs => rs.map(r => r.dataset.sid).join()), ao0 = await ao(), an0 = await staged();
	await page.focus(grip(1));
	await page.keyboard.press('Space');
	await page.keyboard.press('ArrowDown');
	await page.keyboard.press('Space');
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, an0).catch(() => errors.push('ACL move did not stage'));
	if (await ao() === ao0) errors.push('ACL move did not change the order');
	// A switch edit is staged into Unsaved Changes without Save.
	await page.goto(`${base}/admin/services/xcore-panel/settings`, { waitUntil: 'networkidle0' });
	await page.waitForSelector('#f-killswitch');
	const before = await staged();
	// Cancel keeps the old state and stages nothing; confirm stages it.
	await page.click('#f-killswitch');
	await page.waitForSelector('.modal .cbi-button-negative');
	await page.screenshot({ path: `${out}confirm.png` });
	await page.click('.modal .cbi-button:not(.cbi-button-negative)');
	if (!(await page.$eval('#f-killswitch', e => e.checked)) || await staged() != before) errors.push('cancel changed the switch');
	await page.waitForFunction(() => !document.querySelector('.modal-overlay-active'));
	await page.click('#f-killswitch');
	await page.click('.modal .cbi-button-negative');
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, before);
	await page.reload({ waitUntil: 'networkidle0' });
	await page.waitForSelector('#f-killswitch');
	if (await page.$eval('#f-killswitch', e => e.checked)) errors.push('staged switch lost on reload');
	await page.screenshot({ path: `${out}staged.png` });
	// Nodes: collapsed by default, bad links rejected, protocol rows, add and edit.
	await shot('admin/services/xcore-panel/nodes', 'nodes', '.xcore-panel #add-node');
	if (await page.$('#ng-sub1:not([hidden])')) errors.push('subscription nodes not collapsed');
	await page.evaluate(() => [...document.querySelectorAll('.xcore-panel button')].find(b => b.textContent == 'Show nodes').click());
	await page.waitForSelector('#ng-sub1 table.nodes .proto');
	await page.screenshot({ path: `${out}nodes-open.png`, fullPage: true });
	const nodeRows = () => page.$$eval('#ng-own tbody tr', r => r.length);
	const own0 = await nodeRows();
	await page.click('#add-node');
	await page.type('#nf-links', 'vless://bad');
	await page.click('#node-form button[type=submit]');
	await page.waitForSelector('#nf-links-err:not([hidden])');
	if (!(await page.$eval('#nf-links-err', e => e.textContent)).startsWith('Line 1:') || await nodeRows() != own0) errors.push('bad link not rejected');
	await page.evaluate(() => document.querySelector('[data-how=manual]').click());
	const shown = id => page.$eval('#' + id, e => !e.closest('.row').hidden);
	for (const [ p, on, off ] of [ [ 'vless', 'nf-id', 'nf-secret-key' ], [ 'hysteria', 'nf-obfs', 'nf-net' ], [ 'wireguard', 'nf-secret-key', 'nf-sec' ] ]) {
		await page.select('#nf-proto', p);
		if (!(await shown(on)) || await shown(off)) errors.push(`${p}: wrong form rows`);
	}
	await page.select('#nf-proto', 'vless');
	const n3 = await staged();
	await page.evaluate(() => {
		const s = (id, v) => { document.getElementById(id).value = v; };
		s('nf-name', 'Added node'); s('nf-addr', 'example.com'); s('nf-port', '443'); s('nf-id', '00000000-0000-0000-0000-000000000000');
		s('nf-sni', 'example.com'); s('nf-pbk', 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA');
	});
	await page.screenshot({ path: `${out}nodes-form.png`, fullPage: true });
	await page.click('#node-form button[type=submit]');
	await page.waitForFunction(n => document.querySelectorAll('#ng-own tbody tr').length > n, { timeout: 5000 }, own0).catch(() => errors.push('node not added'));
	await page.waitForFunction(n => +((document.querySelector('[data-indicator="uci-changes"]')?.textContent || '').match(/\d+/) || [ 0 ])[0] > n, { timeout: 5000 }, n3).catch(() => errors.push('node add did not stage'));
	await page.evaluate(() => [...document.querySelectorAll('#ng-own tr')].find(r => r.textContent.includes('Own server')).querySelector('button.ghost').click());
	await page.waitForFunction(() => document.getElementById('nf-addr').value == 'example.com' && document.getElementById('nf-proto').value == 'trojan', { timeout: 5000 }).catch(() => errors.push('edit not prefilled'));
	if (await page.$eval('#nf-alpn', e => e.value) != 'h2,h3') errors.push('edit dropped an ALPN value the list lacks');
	await page.screenshot({ path: `${out}nodes-edit.png`, fullPage: true });
	// Job banner states, from a patched status reply.
	for (const st of [ 'running', 'ok', 'error' ]) {
		await page.setRequestInterception(true);
		const h = async req => {
			const body = req.postData() || '';
			if (!req.url().includes('/ubus') || !body.includes('"status"')) return req.continue();
			const res = await fetch(req.url(), { method: 'POST', headers: req.headers(), body }), j = await res.json();
			(Array.isArray(j) ? j : [ j ]).forEach(x => { if (x.result && x.result[1] && 'running' in x.result[1]) x.result[1].job = { state: st, what: 'sub', msg: '2 nodes' }; });
			req.respond({ status: 200, contentType: 'application/json', body: JSON.stringify(j) });
		};
		page.on('request', h);
		await shot('admin/services/xcore-panel/updates', `job-${st}`, '.xcore-panel .cron');
		const cls = await page.$eval('.xcore-panel .job', e => e.className).catch(() => '');
		// A success this page never saw running is hidden.
		if (st == 'ok' ? cls : !cls.includes(st == 'running' ? 'running' : 'bad')) errors.push(`job banner ${st}: class "${cls}"`);
		page.off('request', h);
		await page.setRequestInterception(false);
	}
} catch (e) {
	errors.push(`script: ${e.message}`);
	await page.screenshot({ path: `${out}failed.png`, fullPage: true });
}
await browser.close();
if (errors.length) { console.error(errors.join('\n')); process.exit(1); }
