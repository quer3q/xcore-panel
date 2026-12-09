// Calls the rpcd plugin methods directly with fake state files.
import * as fs from 'fs';

let m = loadfile('root/usr/share/rpcd/ucode/xcore-panel.uc')()["xcore-panel"];
function eq(a, b, what) { if (sprintf('%J', a) != sprintf('%J', b)) die(`${what}: got ${sprintf('%J', a)}, want ${sprintf('%J', b)}`); }
function sys(c) { system(c); }

sys('mkdir -p /var/run/xcore-panel /var/etc/xcore-panel /etc/xcore-panel; rm -rf /var/run/xcore-panel/job.lock /var/run/xcore-panel/job.json');
fs.writefile('/var/etc/xcore-panel/problems.json', '[\n{"level":"warn","msg":"x"}\n]\n');
fs.writefile('/var/run/xcore-panel/job.json', '{"what":"geo","state":"ok"}');

let s = m.status.call({ args: {} });
eq(s.running, false, 'running');
eq(s.pid, null, 'pid');
eq(s.problems, [{ level: 'warn', msg: 'x' }], 'problems');
eq(s.job, { what: 'geo', state: 'ok' }, 'job');
fs.writefile('/var/run/xcore-panel/job.json', sprintf('{"what":"geo","state":"error","finished":%d}', time() - 90000));
eq(m.status.call({ args: {} }).job, null, 'day-old job dropped');
fs.writefile('/var/run/xcore-panel/job.json', '{"what":"geo","state":"ok"}');
if (!(s.geo.geoip.size > 0 && s.geo.geosite.size > 0)) die('geo files');
if (!s.xray.version) die('no xray version');

let r = m.check.call({ args: { matches: ['10.0.0.0/8', '1.2.3.4/99'] } });
eq(length(r.results), 2, 'check count');
eq(r.results[0], { match: '10.0.0.0/8', error: null }, 'check ok');
if (!r.results[1].error) die('bad CIDR passed');

let q = m.lookup.call({ args: { query: 'a;b' } });
eq([ q.ok, type(q.error) ], [ false, 'string' ], 'lookup rejects input');
q = m.lookup.call({ args: { query: 'example.com' } });
eq([ q.ok, q.kind, type(q.geo) ], [ true, 'domain', 'array' ], 'lookup domain');
q = m.lookup.call({ args: { query: '192.0.2.1' } });
eq([ q.ok, q.kind ], [ true, 'ip' ], 'lookup ip');

let k = m.link.call({ args: { link: 'trojan://pw@example.com:443?security=tls&sni=example.com#t' } });
eq([k.ok, k.fields.password, k.summary], [true, 'pw', 'RAW, TLS'], 'link parse');
eq(m.link.call({ args: { fields: k.fields } }), { ok: true, link: 'trojan://pw@example.com:443?type=raw&security=tls&sni=example.com#t' }, 'link build');
eq(m.link.call({ args: { link: 'foo://x' } }).ok, false, 'link bad scheme');
eq(m.link.call({ args: { fields: { protocol: 'vless' } } }).ok, false, 'link bad fields');
eq(m.link.call({ args: {} }).ok, false, 'link empty');

let l = m.log.call({ args: { lines: 3 } });
if (type(l.lines) != 'array' || length(l.lines) > 3) die('log shape');

eq(m.update.call({ args: { what: 'xray-install', arg: 'a;b' } }).started, false, 'bad tag');
eq(m.update.call({ args: { what: 'rm' } }).started, false, 'bad what');
fs.writefile('/var/run/xcore-panel/job.lock', '1'); // pid 1 is alive
eq(m.update.call({ args: { what: 'geo' } }).started, false, 'locked');
fs.unlink('/var/run/xcore-panel/job.lock');
eq(m.service.call({ args: { action: 'nuke' } }).ok, false, 'bad action');
sys('mkdir -p /etc/zapret2; touch /etc/init.d/zapret2');
fs.writefile('/etc/zapret2/config', '#FILTER_MARK=0x1\nFILTER_MARK=0x08000000\n');
let z = m.zapret.call({ args: {} });
eq([z.installed, z.running, z.filter_mark, z.procs], [true, false, '0x08000000', []], 'zapret');
sys('rm -f /etc/init.d/zapret2');
eq(m.zapret.call({ args: {} }).installed, false, 'zapret not installed');
print('rpcd_test ok\n');
