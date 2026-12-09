import { codes, cidrs } from 'geodat';
import { writefile, stat } from 'fs';

function eq(a, b, msg) { if (a != b) { warn(`FAIL ${msg}: ${a} != ${b}\n`); exit(1); } }
function ld(tag, body) { return chr(tag, length(body)) + body; }

let ip = (a, b, c, d, pre) => ld(0x12, ld(0x0a, chr(a, b, c, d)) + chr(0x10, pre));
let v6 = ld(0x12, ld(0x0a, '0123456789abcdef') + chr(0x10, 32));
let geoip = ld(0x0a, ld(0x0a, 'TEST') + ip(192, 0, 2, 0, 24) + ip(198, 51, 100, 0, 24) + v6) +
	ld(0x0a, ld(0x0a, 'AA') + ip(10, 0, 0, 0, 8));
let site = ld(0x0a, ld(0x0a, 'EXAMPLE') + ld(0x12, ld(0x0a, 'x') + chr(0x10, 2)));
writefile('/tmp/t-geoip.dat', geoip);
writefile('/tmp/t-geosite.dat', site);

eq(join(',', codes('/tmp/t-geoip.dat')), 'aa,test', 'geoip codes');
eq(join(',', codes('/tmp/t-geosite.dat')), 'example', 'geosite codes');
eq(join(',', cidrs('/tmp/t-geoip.dat', 'Test')), '192.0.2.0/24,198.51.100.0/24', 'cidrs');
eq(cidrs('/tmp/t-geoip.dat', 'nope'), null, 'missing');

if (stat('tests/.cache/bundle/geoip.dat')) {
	eq('telegram' in codes('tests/.cache/bundle/geoip.dat'), true, 'real telegram');
	eq(length(cidrs('tests/.cache/bundle/geoip.dat', 'telegram')) > 0, true, 'real cidrs');
}
print('geodat ok\n');
