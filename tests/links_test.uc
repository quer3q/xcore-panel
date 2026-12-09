import { parse, build, parse_subscription } from 'links';
import { writefile } from 'fs';

const ID = '00000000-0000-0000-0000-000000000000';
function eq(a, b, msg) { if (sprintf('%J', a) != sprintf('%J', b)) { warn(`FAIL ${msg}: ${sprintf('%J', a)} != ${sprintf('%J', b)}\n`); exit(1); } }

let r = parse(`vless://${ID}@example.com:443?type=tcp&security=reality&sni=example.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=ab&spx=%2F&flow=xtls-rprx-vision#n1`);
eq(r.protocol, 'vless', 'proto');
eq(r.port, 443, 'port');
eq(r.outbound.settings.vnext[0].users[0].flow, 'xtls-rprx-vision', 'flow');
eq(r.outbound.settings.vnext[0].users[0].encryption, 'none', 'enc');
eq(r.outbound.streamSettings.realitySettings.publicKey, 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 'pbk');
eq(r.outbound.streamSettings.realitySettings.spiderX, '/', 'spx');

let r2 = parse(`vless://${ID}@example.com:8443?type=xhttp&security=tls&sni=example.com&alpn=h2,http/1.1&host=example.com&path=%2Fp&mode=packet-up&extra=%7B%22xPaddingBytes%22%3A%22100-200%22%7D#My%20Node%20%E2%9C%93`);
eq(r2.name, 'My Node ✓', 'name');
eq(r2.outbound.streamSettings.xhttpSettings.path, '/p', 'xhttp path');
eq(r2.outbound.streamSettings.xhttpSettings.mode, 'packet-up', 'xhttp mode');
eq(r2.outbound.streamSettings.xhttpSettings.extra.xPaddingBytes, '100-200', 'extra');
eq(r2.outbound.streamSettings.tlsSettings.alpn[1], 'http/1.1', 'alpn');

let r3 = parse('trojan://secret@example.com:443?type=ws&security=tls&sni=example.com&path=%2Fws&host=example.com#t');
eq(r3.outbound.settings.servers[0].password, 'secret', 'trojan pw');
eq(r3.outbound.streamSettings.wsSettings.path, '/ws', 'ws path');

eq(parse('trojan://p@example.com:443#b').error != null, true, 'trojan without tls');
eq(parse(`vless://${ID}@example.com:443?security=reality&sni=example.com#b`).error != null, true, 'reality without pbk');
eq(parse(`vless://${ID}@example.com:443?type=xhttp&extra=%7Bbad#b`).error != null, true, 'bad extra');
eq(parse(`vless://${ID}@example.com:443?security=tls&allowInsecure=1#b`).outbound.streamSettings.tlsSettings.allowInsecure, null, 'allowInsecure dropped');
eq(parse('foo://abc@example.com:1#x').error != null, true, 'unsupported');

// build -> parse gives the same fields; the xray outbound shape is proven by gen_test
const PBK = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', KEY = 'gNcvDBcmfEsq9n5+Ycjys0FXVQxOtrK6Gnd5pMqkOWo=';
function same(a, b, msg) {
	let ks = {};
	for (let k in a) ks[k] = 1;
	for (let k in b) ks[k] = 1;
	for (let k in ks) eq(sprintf('%J', a[k]), sprintf('%J', b[k]), `${msg}: field ${k}`);
}
function rt(f, msg, sum) {
	let b = build(f);
	eq(b.error, null, `${msg}: build`);
	let p = parse(b.link);
	eq(p.error, null, `${msg}: parse of ${b.link}`);
	same(f, p.fields, msg);
	if (sum) eq(p.summary, sum, `${msg}: summary`);
	return p;
}
const T = { security: 'tls', sni: 'example.com', fp: 'chrome', alpn: 'h2,http/1.1' };
const E = { address: 'example.com', port: 443 };
rt({ ...E, name: 'v reality', protocol: 'vless', id: ID, flow: 'xtls-rprx-vision', encryption: 'none', network: 'raw', security: 'reality', sni: 'example.com', fp: 'chrome', pbk: PBK, sid: 'ab', spx: '/', mldsa: 'BBBB' }, 'vless reality', 'RAW, REALITY, Vision');
rt({ ...E, ...T, name: 'Node ✓ 1', protocol: 'vless', id: ID, encryption: 'none', network: 'xhttp', mode: 'auto', path: '/p', host: 'example.com', extra: '{"xPaddingBytes":"100-200"}', pin: 'aa', ech: 'bb' }, 'vless xhttp', 'XHTTP, TLS');
rt({ ...E, ...T, name: 'g', protocol: 'vless', id: ID, encryption: 'none', network: 'grpc', service_name: 'svc', grpc_mode: 'multi' }, 'vless grpc', 'gRPC, TLS');
rt({ ...E, ...T, name: 'w', protocol: 'vless', id: ID, encryption: 'none', network: 'ws', path: '/ws', host: 'example.com' }, 'vless ws', 'WebSocket, TLS');
rt({ ...E, ...T, name: 'h', protocol: 'vless', id: ID, encryption: 'none', network: 'httpupgrade', path: '/h', host: 'example.com' }, 'vless httpupgrade', 'HttpUpgrade, TLS');
rt({ ...E, name: 'k', protocol: 'vmess', id: ID, vmess_security: 'auto', network: 'kcp', security: 'none', header: 'srtp', seed: 's', kcp_mtu: '1300' }, 'vmess kcp', 'mKCP');
rt({ ...E, name: 'vm', protocol: 'vmess', id: ID, vmess_security: 'aes-128-gcm', network: 'ws', ...T, path: '/ws', host: 'example.com', pin: 'aa' }, 'vmess ws', 'WebSocket, TLS');
rt({ ...E, name: 'vm', protocol: 'vmess', id: ID, vmess_security: 'auto', network: 'raw', security: 'none', header: 'http', path: '/', host: 'example.com' }, 'vmess raw http');
rt({ ...E, ...T, name: 'vm', protocol: 'vmess', id: ID, vmess_security: 'auto', network: 'grpc', service_name: 'svc', grpc_mode: 'gun' }, 'vmess grpc');
rt({ ...E, ...T, name: 'vm', protocol: 'vmess', id: ID, vmess_security: 'auto', network: 'xhttp', mode: 'auto', path: '/p', extra: '{"a":1}' }, 'vmess xhttp');
rt({ ...E, ...T, name: 't', protocol: 'trojan', password: 'p:w/d', network: 'ws', path: '/ws' }, 'trojan');
rt({ ...E, name: 't', protocol: 'trojan', password: 'pw', network: 'raw', security: 'reality', sni: 'example.com', fp: 'chrome', pbk: PBK }, 'trojan reality');
rt({ ...E, name: 's', protocol: 'shadowsocks', method: 'aes-128-gcm', password: 'p@ss', uot: '1', network: 'raw', security: 'none' }, 'ss');
rt({ ...E, name: 's', protocol: 'shadowsocks', method: '2022-blake3-aes-128-gcm', password: KEY, network: 'raw', security: 'none' }, 'ss 2022');
rt({ ...E, port: 1080, name: 'so', protocol: 'socks', user: 'u', password: 'p:w', network: 'raw', security: 'none' }, 'socks');
rt({ ...E, port: 1080, name: 'so', protocol: 'socks', network: 'raw', security: 'none' }, 'socks no auth');
rt({ ...E, port: 8080, name: 'ht', protocol: 'http', user: 'u', password: 'pw', network: 'raw', security: 'tls', sni: 'example.com' }, 'https');
rt({ ...E, port: 8080, name: 'ht', protocol: 'http', network: 'raw', security: 'none' }, 'http');
rt({ ...E, name: 'hy', protocol: 'hysteria', password: 'pw', security: 'tls', sni: 'example.com', alpn: 'h3', pin: 'aa', obfs: 'salamander', obfs_password: 'ob', hop: '20000-30000', hop_interval: '30', up: '50', down: '100' }, 'hysteria', 'QUIC, TLS');
rt({ ...E, port: 51820, name: 'wg', protocol: 'wireguard', secret_key: KEY, peer_public_key: KEY, psk: KEY, local_address: '10.0.0.2/32,fd00::2/128', mtu: '1280', reserved: '1,2,3', keepalive: '25', remote_dns: '1.1.1.1' }, 'wireguard', 'UDP');
rt({ ...E, name: 'mq', protocol: 'masque', security: 'tls', sni: 'example.com', alpn: 'h3', masque_path: '/.well-known/masque/ip/{target}/{ipproto}/', masque_headers: 'Authorization: Bearer x\nX-A: b', remote_dns: '1.1.1.1,1.0.0.1' }, 'masque', 'HTTP/3, TLS');
eq(parse(build({ ...E, name: 'mq', protocol: 'masque', security: 'tls', alpn: 'h2' }).link).summary, 'HTTP/2, TLS', 'masque h2 summary');
rt({ address: '2001:db8::1', port: 443, name: 'v6', protocol: 'trojan', password: 'p', network: 'raw', security: 'tls', sni: 'example.com' }, 'ipv6');

// links as clients write them
const vm = parse('vmess://' + b64enc('{"v":"2","ps":"vm one","add":"example.com","port":"443","id":"' + ID + '","scy":"auto","net":"ws","type":"none","host":"example.com","path":"/ws","tls":"tls","sni":"example.com","alpn":"h2","fp":"chrome"}'));
eq([vm.name, vm.port, vm.fields.path, vm.fields.vmess_security, vm.outbound.streamSettings.wsSettings.path], ['vm one', 443, '/ws', 'auto', '/ws'], 'vmess link');
const ss1 = parse('ss://' + replace(b64enc('aes-256-gcm:pw'), /=+$/, '') + '@example.com:8388/?uot=1#ss%201');
eq([ss1.name, ss1.fields.method, ss1.fields.password, ss1.fields.uot], ['ss 1', 'aes-256-gcm', 'pw', '1'], 'ss sip002');
const ss2 = parse('ss://' + b64enc('aes-256-gcm:pw@example.com:8388') + '#old');
eq([ss2.address, ss2.port, ss2.fields.password], ['example.com', 8388, 'pw'], 'ss legacy');
const ss3 = parse('ss://2022-blake3-aes-128-gcm:' + replace(KEY, /\+/g, '%2B') + '@example.com:8388');
eq([ss3.name, ss3.fields.method, ss3.fields.password], ['example.com', '2022-blake3-aes-128-gcm', KEY], 'ss 2022 plain');
const hy = parse('hy2://pw@example.com:443/?sni=example.com&obfs=salamander&obfs-password=ob&alpn=h3&pinSHA256=aa&mport=20000-30000&insecure=1#hy');
eq([hy.protocol, hy.fields.hop, hy.outbound.streamSettings.finalmask.udp[0].type, hy.outbound.streamSettings.finalmask.quicParams.udpHop.ports], ['hysteria', '20000-30000', 'salamander', '20000-30000'], 'hy2 link');
eq(hy.outbound.streamSettings.tlsSettings.allowInsecure, null, 'hy2 insecure dropped');
const wg = parse('wg://' + replace(KEY, /\+/g, '%2B') + '@example.com:51820?publickey=' + replace(KEY, /\+/g, '%2B') + '&address=10.0.0.2/32&reserved=1,2,3#wg');
eq([wg.fields.secret_key, wg.outbound.settings.reserved, wg.outbound.settings.peers[0].endpoint], [KEY, [1, 2, 3], 'example.com:51820'], 'wg link');
eq(parse('socks5://' + b64enc('u:p') + '@example.com:1080').outbound.settings.servers[0].users[0].pass, 'p', 'socks b64 userinfo');
eq(parse('https://u:p@example.com:443#h').fields.security, 'tls', 'https is tls');
eq(parse(`vless://${ID}@example.com:443?security=tls&type=kcp&headerType=wechat-video&seed=s#k`).outbound.streamSettings.finalmask.udp[0].settings.header, 'wechat', 'kcp header');

// errors
for (let l in ['foo://x@example.com:1', 'vless://x', `vless://${ID}@example.com:0#a`, `vless://${ID}@example.com:70000#a`, 'trojan://p@example.com:443#b',
	`vmess://${b64enc('{"add":"example.com","port":"443","id":"' + ID + '","tls":""}')}x`, 'ss://@example.com:1', 'wireguard://k@example.com:1',
	`vless://${ID}@example.com:443?type=h2&security=tls`, 'masque://example.com:443?headers=' + b64enc('nocolon')])
	eq(parse(l).error != null, true, 'error: ' + l);
const bad = { ...E, name: 'x', protocol: 'vmess', id: ID, network: 'raw' };
eq(build({ ...bad, security: 'reality', pbk: PBK }).error != null, true, 'reality on vmess');
eq(build({ ...bad, protocol: 'trojan', password: 'p', security: 'none' }).error != null, true, 'trojan without tls');
eq(build({ ...bad, protocol: 'hysteria', password: 'p', security: 'none' }).error != null, true, 'hysteria without tls');
eq(build({ ...bad, protocol: 'masque', security: 'none' }).error != null, true, 'masque without tls');
eq(build({ ...bad, security: 'none', port: 'x' }).error != null, true, 'bad port');
eq(build({ ...bad, protocol: 'nope' }).error != null, true, 'unknown protocol');
eq(build({ ...bad, protocol: 'wireguard', secret_key: KEY, reserved: '1,2' }).error != null, true, 'bad reserved');
eq(build({ ...bad, security: 'none', protocol: 'vless', id: '' }).error != null, true, 'missing id');

let plain = `vless://${ID}@example.com:443#a\n\ntrojan://p@example.com:443#b\nss://x@example.com:1#c\n`;
eq(length(parse_subscription(plain).links), 3, 'plain sub');
let enc = replace(replace(b64enc(plain), /=+$/, ''), /\+/g, '-');
eq(length(parse_subscription(enc).links), 3, 'b64 sub');

// hysteria2 URI: no port means 443; a port list in the authority is port hopping
const hy = parse('hysteria2://pw@example.com/?sni=example.com#h');
eq(hy.fields.port, 443, 'hy2 default port');
const hy2 = parse('hy2://pw@example.com:123,5000-6000/?sni=example.com#h');
eq(hy2.fields.port, 123, 'hy2 first port');
eq(hy2.fields.hop, '123,5000-6000', 'hy2 port list');
eq(parse('trojan://p@example.com/?security=tls#t').error != null, true, 'portless trojan');
eq(parse('hysteria2://pw@example.com:443/?sni=example.com&mport=123,70000#h').error != null, true, 'hop port too big');
eq(parse('hysteria2://pw@example.com:443/?sni=example.com&mport=6000-5000#h').error != null, true, 'hop range reversed');
// SIP002: plain method:password for 2022 methods
eq(index(build({ name: 's', protocol: 'shadowsocks', address: 'example.com', port: 8388, method: '2022-blake3-aes-128-gcm', password: 'a+b/c=', network: 'raw', security: 'none' }).link, 'ss://2022-blake3-aes-128-gcm:a%2Bb%2Fc%3D@'), 0, 'ss2022 userinfo');

if (getenv('XCORE_PANEL_DUMP')) writefile(getenv('XCORE_PANEL_DUMP'), sprintf('%J\n', [r.outbound, r2.outbound, r3.outbound]));
print('links ok\n');
