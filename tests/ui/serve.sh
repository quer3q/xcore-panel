#!/bin/sh
# Boots LuCI with this repo's files in a container: http://localhost:8080, user root, empty password.
set -e
cd "$(dirname "$0")/../.."
mkdir -p tests/.cache
docker rm -f xcore-panel-ui >/dev/null 2>&1 || true
docker run -d --name xcore-panel-ui -p 8080:80 \
	openwrt/rootfs:aarch64_generic-v25.12.5 sleep infinity >/dev/null
docker exec xcore-panel-ui sh -c 'mkdir -p /var/lock; apk update >/dev/null &&
	apk add luci-base luci-mod-admin-full luci-theme-bootstrap rpcd rpcd-mod-ucode uhttpd ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus >/dev/null'
docker cp root/. xcore-panel-ui:/
# The bundled core and geodata from `make bundle`.
docker exec xcore-panel-ui mkdir -p /usr/share/xcore-panel/bin /usr/share/xcore-panel/geo
docker cp tests/.cache/bundle/xray xcore-panel-ui:/usr/share/xcore-panel/bin/xray
docker cp tests/.cache/bundle/geoip.dat xcore-panel-ui:/usr/share/xcore-panel/geo/
docker cp tests/.cache/bundle/geosite.dat xcore-panel-ui:/usr/share/xcore-panel/geo/
docker cp tests/ui/fixture.uci xcore-panel-ui:/etc/config/xcore-panel
docker cp tests/ui/fake-system.uc xcore-panel-ui:/tmp/
docker exec -d xcore-panel-ui sh -c '
	chown -R 0:0 /etc /usr/share /www
	for f in 00_uhttpd_ubus 30_luci-theme-bootstrap 50_luci-mod-admin-full; do sh /etc/uci-defaults/$f; done
	mkdir -p /var/run/ubus /var/etc/xcore-panel
	# No procd here: start what /etc/init.d/uhttpd would pass from /etc/config/uhttpd.
	ubusd -s /var/run/ubus/ubus.sock &
	sleep 1
	rpcd -s /var/run/ubus/ubus.sock &
	ucode /tmp/fake-system.uc &
	uhttpd -f -h /www -r OpenWrt -x /cgi-bin -u /ubus -U /var/run/ubus/ubus.sock -p 0.0.0.0:80 -t 60 -T 30 -n 3 -N 100 &
	'
for i in $(seq 30); do
	# 403 is the login page.
	[ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/cgi-bin/luci/)" = 403 ] && exit 0
	sleep 1
done
echo "LuCI did not come up" >&2; exit 1
