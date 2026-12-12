import { popen, readfile } from 'fs';

function eq(a, b, msg) { if (sprintf('%J', a) != sprintf('%J', b)) { warn(`FAIL ${msg}: ${sprintf('%J', a)} != ${sprintf('%J', b)}\n`); exit(1); } }
function gen(dir) {
	let p = popen(`XCORE_PANEL_CONFDIR=/w/tests/fixtures/${dir} ucode -L /w/root/usr/share/xcore-panel/lib /w/root/usr/share/xcore-panel/gen.uc -o /tmp/gen-t-${dir}`);
	let o = p.read('all');
	return { out: o, code: p.close() };
}

let r = gen('gen');
eq(r.code, 0, 'gen exit');
let c = json(readfile('/tmp/gen-t-gen/config.json'));
let srv = c.dns.servers;
eq(srv[0].port, 53, 'dns: dnsmasq first');
eq(srv[1].address, '127.0.0.1', 'dns: direct rule'); // protocol rule has no domains
eq(srv[2].address, 'fakedns', 'dns: marked rule uses fakedns');
eq(srv[3].port, 5353, 'dns: marked direct resolves real IPs via dns_direct');
eq(join(',', srv[4].domains), 'geosite:telegram,domain:example.org', 'dns: proxy rule fakedns');
eq(srv[5].address + srv[5].tag, '8.8.8.8dns-node-n1', 'dns: remote_dns through the node');
eq(srv[5].port, 53, 'dns: remote_dns default port');
eq(srv[7].tag, 'dns-bal-b1', 'dns: remote_dns through the balancer');
eq(srv[-1].port, 5353, 'dns: final direct');
eq(srv[-1].skipFallback, null, 'dns: final has no skipFallback');
eq(c.dns.disableFallbackIfMatch, null, 'dns: no disableFallbackIfMatch');
eq(c.log, { loglevel: 'none', access: 'none', dnsLog: false }, 'logging off by default');
eq(length(filter(c.dns.servers, (s) => s.address == 'fakedns')) > 0, true, 'fakedns on by default');
eq(c.routing.rules[1].inboundTag[0] + c.routing.rules[1].outboundTag, 'dns-node-n1node-n1', 'dns route before rules');
eq(c.routing.rules[2].balancerTag, 'bal-b1', 'dns route to balancer');
eq(filter(c.outbounds, (o) => o.tag == 'node-n1')[0].targetStrategy, 'UseIPv4', 'proxy resolves target locally');

eq(c.routing.rules[0].outboundTag, 'dns-out', 'dns-in rule first');
eq(length(filter(c.routing.rules, (x) => x.ip && x.ip[0] == '127.0.0.0/8' && x.outboundTag == 'direct')), 1, 'loopback direct');
let dout = filter(c.outbounds, (o) => o.tag == 'dns-out')[0].settings;
eq([dout.userLevel, c.policy.levels['1'].connIdle, dout.rules[-1].action, dout.rules[1].qType], [1, 5, 'direct', 65], 'dns-out: short level, other types forwarded');
eq(c.inbounds[0].sniffing.routeOnly, false, 'rule mode: no routeOnly');
eq(c.observatory.probeInterval, '5m', 'default probe interval');
eq(c.policy.levels['0'].handshake + '/' + c.policy.levels['0'].connIdle, '15/120', 'policy timeouts');
// rule 'Proxy' = domain, ip rules; BitTorrent = protocol rule
let rr = filter(c.routing.rules, (x) => x.outboundTag == 'node-n1' && !x.inboundTag);
eq(length(rr), 2, 'proxy rule split in domain+ip');
let quic = filter(c.routing.rules, (x) => x.port == '443' && x.outboundTag == 'block');
eq(length(quic), 6, 'block QUIC: node rule domain+ip, balancer rules nf+r2..r4');
eq(quic[0].network, 'udp', 'block QUIC is UDP only');
eq(index(c.routing.rules, quic[0]) < index(c.routing.rules, rr[0]), true, 'block QUIC before the rule');
eq(length(filter(c.routing.rules, (x) => x.protocol)), 1, 'protocol rule');
eq(c.routing.rules[-1].network, 'tcp,udp', 'default last');

let m = filter(c.outbounds, (o) => o.tag == 'direct-m8000000')[0];
eq(m.streamSettings.sockopt.mark, 0x08000000, 'mark clone');
eq(length(filter(c.routing.rules, (x) => x.outboundTag == 'direct-m8000000')), 1, 'rule uses clone');
let bs = {};
for (let b in c.routing.balancers) bs[b.tag] = b;
eq(bs['bal-b1'].selector[0], 'bal-b1-', 'balancer selector');
eq(bs['bal-b1'].strategy.type + length(c.observatory.subjectSelector), 'leastPing1', 'leastPing uses observatory');
eq(c.observatory.probeUrl, 'https://www.google.com/generate_204', 'default probe url');
eq(bs['bal-b2'].strategy, { type: 'leastLoad', settings: { expected: 1, tolerance: 0.1 } }, 'leastLoad settings');
eq(c.burstObservatory.pingConfig.destination, 'https://example.com/generate_204', 'leastLoad uses burstObservatory');
eq([bs['bal-b3'].strategy.type, bs['bal-b4'].strategy.type], ['random', 'roundRobin'], 'random, roundRobin');
eq(length(filter(c.outbounds, (o) => index(o.tag, 'bal-b3-') == 0)), 2, 'balancer nodes from list');
eq(index(readfile('/tmp/gen-t-gen/xcore-panel.nft'), '198.18.0.0/15') > 0, true, 'nft sends the fake pool to tproxy');

// comment and blank matches are ignored
eq(length(filter(c.routing.rules, (x) => x.domain && 'domain:example.com' in x.domain)), 1, 'comment lines skipped');

// all mode: sniffed names only route, IP rules still apply
system("mkdir -p /tmp/gen-t-all && sed \"s/mode 'rule'/mode 'all'/\" /w/tests/fixtures/gen/xcore-panel > /tmp/gen-t-all/xcore-panel");
system("XCORE_PANEL_CONFDIR=/tmp/gen-t-all ucode -L /w/root/usr/share/xcore-panel/lib /w/root/usr/share/xcore-panel/gen.uc -o /tmp/gen-t-all/o >/dev/null");
eq(json(readfile('/tmp/gen-t-all/o/config.json')).inbounds[0].sniffing, { enabled: true, destOverride: ['http', 'tls', 'quic', 'fakedns'], routeOnly: true }, 'all mode: routeOnly sniffing');

// fakedns off
r = gen('gen_nofake');
eq(r.code, 0, 'nofake exit');
c = json(readfile('/tmp/gen-t-gen_nofake/config.json'));
eq(c.fakedns, null, 'no fakedns section');
eq(length(filter(c.dns.servers, (s) => s.address == 'fakedns')), 0, 'no fakedns server');
eq(index(join(',', c.inbounds[0].sniffing.destOverride), 'fakedns'), -1, 'no fakedns sniffing');
eq(c.log, { loglevel: 'warning', access: '', dnsLog: true }, 'logging on');
eq(index(readfile('/tmp/gen-t-gen_nofake/xcore-panel.nft'), '198.18.0.0/15'), -1, 'nft: no fake pool');

r = gen('gen_bad');
eq(r.code, 1, 'bad geosite exit');
eq(json(trim(r.out)).level, 'error', 'bad geosite error');

// ACLs: the gen fixture plus fixtures/acl/acls
system('mkdir -p /tmp/gen-t-acl && cat /w/tests/fixtures/gen/xcore-panel /w/tests/fixtures/acl/acls > /tmp/gen-t-acl/xcore-panel');
system('XCORE_PANEL_CONFDIR=/tmp/gen-t-acl ucode -L /w/root/usr/share/xcore-panel/lib /w/root/usr/share/xcore-panel/gen.uc -o /tmp/gen-t-acl/o >/dev/null');
c = json(readfile('/tmp/gen-t-acl/o/config.json'));
let ib = filter(c.inbounds, (x) => x.tag == 'acl-0')[0];
eq([ib.port, ib.sniffing.destOverride], [10820, ['fakedns']], 'acl inbound');
let ai = index(c.routing.rules, filter(c.routing.rules, (x) => x.inboundTag && x.inboundTag[0] == 'acl-0' && x.network == 'tcp,udp')[0]);
let li = index(c.routing.rules, filter(c.routing.rules, (x) => x.ip && x.ip[0] == '127.0.0.0/8')[0]);
eq([ai, c.routing.rules[ai].outboundTag, c.routing.rules[ai - 1].port], [li + 2, 'node-n1', '443'], 'acl rule after loopback, QUIC block before it');
let nf = readfile('/tmp/gen-t-acl/o/xcore-panel.nft');
eq(index(nf, 'iifname "br-lan" ether saddr { 02:00:00:00:00:01 } return') > 0 &&
	index(nf, 'ip saddr { 198.51.100.5-198.51.100.9 } ip daddr != @bypass4 meta l4proto udp meta mark set 0x00000100 tproxy ip to 127.0.0.1:10820 accept') > 0 &&
	index(nf, 'ip saddr { 203.0.113.7 } goto pre_g') > 0 && index(nf, 'chain rej_g') > 0, true, 'acl nft lines');
let ks = readfile('/tmp/gen-t-acl/o/killswitch.nft');
eq(length(match(ks, /iifname "@LAN@" ip saddr \{ 192.0.2.0\/28 \} return/g)), 2, 'killswitch exempts bypass in both chains');
eq(index(ks, 'iifname "@LAN@" ether saddr { 02:00:00:00:00:02 } oifname != "@LAN@" drop') > 0, true, 'killswitch keeps non-bypass ACL devices blocked');
eq(index(readfile('/tmp/gen-t-gen/killswitch.nft'), 'saddr'), -1, 'no ACL: stock killswitch');
r = gen('gen_acl_bad');
eq([r.code, index(r.out, 'bad source: 1.1.1.1; drop') > 0, index(r.out, 'bad source: 192.0.2.08') > 0], [1, true, true], 'bad ACL sources rejected');
eq(length(filter(c.routing.balancers, (b) => b.tag == 'bal-b1')), 1, 'rule and ACL share one balancer');
