#!/bin/sh
# Runs inside the openwrt/rootfs container with the repo mounted at /w.
mkdir -p /var/lock
apk update >/dev/null && apk add ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus nftables >/dev/null || exit 1
cp -a root/. /
# The bundled core and geodata from `make bundle`, never the OpenWrt xray-core package.
s=/usr/share/xcore-panel
mkdir -p $s/bin $s/geo
cp tests/.cache/bundle/xray $s/bin/ && cp tests/.cache/bundle/*.dat $s/geo/ || exit 1
ln -sf $s/bin/xray /usr/bin/xray
n=0
for t in tests/*_test.uc; do
	[ -e "$t" ] || continue
	echo "== $t"
	ucode -L "$PWD/root/usr/share/xcore-panel/lib" -L "$PWD/tests" "$t" || { echo "FAIL $t"; exit 1; }
	n=$((n+1))
done
for t in tests/*_test.sh; do
	[ -e "$t" ] || continue
	echo "== $t"
	sh "$t" || { echo "FAIL $t"; exit 1; }
	n=$((n+1))
done
echo "OK: $n test files passed"
