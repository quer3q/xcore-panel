import { readfile } from 'fs';

// Reads the protobuf geoip.dat / geosite.dat. Both start with repeated entry=1,
// each entry has country_code=1 and (geoip) repeated cidr=2.

let pos; // read offset, set by varint()

function varint(b, p) {
	let v = 0, m = 1, c = 0x80;
	while (c >= 0x80) {
		c = ord(b, p++);
		v += (c & 0x7f) * m;
		m *= 128;
	}
	pos = p;
	return v;
}

// Calls cb(field, wiretype, value, start, end) for every field in b[p..end);
// value is the integer for varints, else the data start offset.
function walk(b, p, end, cb) {
	while (p < end) {
		let t = varint(b, p), v;
		p = pos;
		let wt = t & 7, f = t >> 3;
		if (wt == 0) {
			v = varint(b, p);
			p = pos;
			if (cb(f, 0, v) === false) return;
		} else if (wt == 2) {
			let n = varint(b, p);
			p = pos;
			if (cb(f, 2, p, p + n) === false) return;
			p += n;
		} else if (wt == 1) p += 8;
		else if (wt == 5) p += 4;
		else return;
	}
}

function entries(path, cb) {
	let b = readfile(path);
	if (b == null) return false;
	walk(b, 0, length(b), (f, wt, s, e) => {
		if (f != 1 || wt != 2) return;
		let code;
		walk(b, s, e, (f2, wt2, s2, e2) => {
			if (f2 == 1 && wt2 == 2) { code = lc(substr(b, s2, e2 - s2)); return false; }
		});
		return cb(code, b, s, e);
	});
	return true;
}

function codes(path) {
	let r = [];
	if (!entries(path, (c) => { push(r, c); })) return null;
	return sort(r);
}

function cidrs(path, code) {
	code = lc(code);
	let r;
	entries(path, (c, b, s, e) => {
		if (c != code) return;
		r = [];
		walk(b, s, e, (f, wt, s2, e2) => {
			if (f != 2 || wt != 2) return;
			let ip, pre = 0;
			walk(b, s2, e2, (f3, wt3, v, e3) => {
				if (f3 == 1 && wt3 == 2) ip = substr(b, v, e3 - v);
				else if (f3 == 2 && wt3 == 0) pre = v;
			});
			if (length(ip) == 4)
				push(r, sprintf('%d.%d.%d.%d/%d', ord(ip, 0), ord(ip, 1), ord(ip, 2), ord(ip, 3), pre));
		});
		return false;
	});
	return r;
}

export { codes, cidrs };
