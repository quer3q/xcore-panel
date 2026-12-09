import { newer, busy } from 'sys';
import * as fs from 'fs';

function eq(a, b, msg) { if (a != b) { warn(`FAIL ${msg}: ${a} != ${b}\n`); exit(1); } }
eq(newer('v26.11.10', '26.11.9'), true, 'newer');
eq(newer('v26.11.9', '26.11.9'), false, 'equal');
eq(newer('v26.2.1', '26.11.9'), false, 'older');
eq(newer('v26.11.9', null), true, 'unknown installed');
// a lock whose pid is gone is stale and removed
fs.writefile('/tmp/sys_t.lock', '99999999');
eq(busy('/tmp/sys_t.lock'), false, 'stale lock');
eq(fs.stat('/tmp/sys_t.lock'), null, 'stale lock removed');
print('sys ok\n');
