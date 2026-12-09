// Stands in for procd's ubus object "system", which LuCI's header reads.
import * as ubus from 'ubus';
import * as uloop from 'uloop';

uloop.init();
let c = ubus.connect('/var/run/ubus/ubus.sock');
c.publish('system', {
	board: { call: () => ({ hostname: 'router', model: 'UI smoke', release: { distribution: 'OpenWrt', version: '25.12.5', description: 'OpenWrt 25.12.5' } }) },
	info: { call: () => ({ uptime: 1000, localtime: time(), load: [ 0, 0, 0 ], memory: { total: 1, free: 1, shared: 0, buffered: 0, available: 1, cached: 0 } }) }
});
uloop.run();
