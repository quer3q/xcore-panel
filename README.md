xcore-panel routes your LAN's traffic through one [xray-core](https://github.com/XTLS/Xray-core) process on an OpenWrt router, with tproxy, FakeDNS and a LuCI page under Services > Xcore-panel. It ships as a signed apk feed with one package, `xcore-panel`.

The package bundles xray-core (`/usr/share/xcore-panel/bin/xray`) and the Loyalsoldier geoip and geosite files (`/usr/share/xcore-panel/geo/`), so it needs no `xray-core` or `v2ray-*` package. Nothing is compiled. The package version is the xray-core version: CI checks XTLS/Xray-core every day and publishes a release when a new stable version comes out.

<p>
  <img src="docs/luci-dark.png" alt="xcore-panel LuCI page, dark theme" width="49%"><img src="docs/luci-light.png" alt="xcore-panel LuCI page, light theme" width="49%">
</p>

## Runtime requirements

- OpenWrt 25.12 or newer (apk, fw4 and nftables).
- Flash: the package is a 20 MB download and takes about 60 MB unpacked (xray-core 31 MB, geodata 27 MB).
- RAM: 128 MB or more. The memory guard restarts xray-core above its limit, which is 100 to 512 MB (default 300 MB); on a 128 MB router set it to 100.
- Dependencies, all from the stock OpenWrt feeds: `luci-base`, `rpcd-mod-ucode`, `ucode`, `ucode-mod-fs`, `ucode-mod-uci`, `ucode-mod-ubus`, `kmod-nft-tproxy`, `kmod-nft-socket`, `kmod-nft-nat`, `curl` and `unzip`.

Routers with 16 or 32 MB of flash, common among mips ones, are too small for it.

## Features

The LuCI page has these tabs and follows LuCI's dark or light mode:

- Routing: ordered rules in xray's syntax (`geosite:`, `geoip:`, `domain:`, `full:`, `keyword:`, `regexp:`, CIDR). Each rule sends traffic to a node, a balancer, Direct or Block, and can set a packet mark. Reorder rows by drag or keyboard.
- Subscriptions: subscription links, refreshed on a schedule.
- Nodes: nodes per subscription, plus your own from share links or a form.
- Balancers: groups of nodes with a strategy.
- Updates: xray-core, geodata and subscriptions, each with a schedule.
- Lookup: takes a domain or an IP and shows which routing rule applies and which geosite and geoip lists contain it.
- ACL: per-device rules. Match a device by MAC, IP, CIDR or IP range and send it to Routing rules, Bypass, Block, a node or a balancer. The first matching ACL rule wins, top to bottom. Devices that match nothing follow the Routing tab.
- Settings: the options below.
- Log: the xcore-panel and xray-core logs.
- zapret2: zapret2's status, and which rules carry the mark it queues (it works with [zapret2-openwrt](https://github.com/quer3q/zapret2-openwrt)).

DNS from the LAN on port 53 goes to xray's FakeDNS, so domain rules work for every device with no setup on the device. With `force_dns` (default 1), the LAN's DoT (port 853) and known DoH servers are blocked, so browsers fall back to plain DNS.

### ACL

Each ACL rule has a name, one or more devices and a target. Block QUIC (default on) applies to node and balancer targets.

- Routing rules: the device follows the Routing tab. Put it above a wider rule to make an exception.
- Bypass: the device stays out of xcore-panel. Its DNS is not redirected, DoT and DoH are not blocked, and nothing is proxied. It also keeps internet while xray-core is down, because the kill switch skips it. This starts after the service has started once since boot.
- Block: the device's IPv4 traffic to the internet is dropped.
- Node or balancer: the device's TCP and UDP to public addresses goes there. The Routing tab is skipped for it.

DNS stays shared. A device on a node or balancer target still asks the router, and the name is restored from FakeDNS. A phone with a private Wi-Fi address needs a fixed address for this network, or an IP match instead.

### Kill switch

`killswitch` (default 1). While `enabled` is 1 and xray-core is not running, LAN to WAN forwarding is dropped. This covers a stop, a failed start and the time between boot and start. Set `enabled` to 0 to lift it. The rule is the nft table `inet xcore_panel_ks`.

### Memory guard

`mem_guard` (default 1) and `mem_limit` in MB (default 300, valid 100 to 512). Cron runs `/etc/init.d/xcore-panel memcheck` every minute. If xray-core uses more than the limit, it logs a line with the tag `xcore-panel` and restarts the service. A value outside 100 to 512 is clamped. A non-number becomes 300. While the guard is on, xray-core runs with `GOMEMLIMIT` at 75% of the limit, so Go frees memory sooner.

`handshake` (default 15 s) and `conn_idle` (default 120 s) set xray-core's policy timeouts (its own defaults are 60 s and 300 s). Shorter timeouts close stuck and idle connections sooner and free their memory.

### Schedules

Cron lines for geo files, subscriptions and the xray restart need their switch: `geo_auto` (default 1), `sub_auto` (default 1), `restart_auto` (default 0). A line is also off when its cron option (`geo_cron`, `sub_cron`, `restart_cron`) is empty. `restart_cron` defaults to `0 5 * * *`. `xray_auto` gates `xray_cron` the same way.

## Install

On the router:

```sh
mkdir -p /etc/apk/keys /etc/apk/repositories.d
wget -O /etc/apk/keys/xcore-panel.pem https://github.com/quer3q/xcore-panel/releases/latest/download/xcore-panel.pem
sha256sum /etc/apk/keys/xcore-panel.pem
```

Compare the key's SHA-256 with the release notes before adding the feed:

```sh
echo "https://github.com/quer3q/xcore-panel/releases/latest/download/packages-$(cat /etc/apk/arch).adb" >> /etc/apk/repositories.d/customfeeds.list
apk update && apk add xcore-panel
```

The install changes nothing on the router: `enabled` is `0`. Open Services > Xcore-panel, add a node and some routing rules, then switch it on in Settings. From the shell:

```sh
uci set xcore-panel.main.enabled=1
uci commit xcore-panel
service xcore-panel restart
```

The defaults: mode `rule` (only matching traffic is proxied), traffic that matches no rule goes `direct`, FakeDNS, `force_dns` and the kill switch are on. The LAN is `br-lan`. tproxy listens on port 10810 and FakeDNS on 5300. Packets get mark `0x100` and routing table 100. Direct names resolve through dnsmasq at `127.0.0.1:53`.

The config is `/etc/config/xcore-panel`, section `main`. LuCI shows the same options in Settings.

- `enabled`: run xcore-panel. `mode`: `rule` or `all` (everything goes through the proxy).
- `default_target`: where traffic that matches no rule goes.
- `fakedns` (default 1): FakeDNS for proxied names. With 0, domain rules work only in mode `all`.
- `force_dns`: block other DNS. `remote_dns`: resolver for proxied names. `dns_direct`: resolver for direct names.
- `log_core`, `log_access`, `log_dns` (default 0): xray-core logs.

Use `apk upgrade xcore-panel` for updates. An upgrade or a reinstall puts back the bundled xray-core and geodata, replacing any you updated from the panel. A sysupgrade drops the package; install it again afterwards (`/etc/config/xcore-panel` is kept).

## Architectures

`cat /etc/apk/arch` on the router shows its architecture. The feed covers the common ones:

- `aarch64_cortex-a53`: MediaTek Filogic (Xiaomi AX3000T, GL.iNet MT3000/MT6000, BPI-R3), Qualcomm IPQ807x/IPQ60xx, Raspberry Pi 3
- `aarch64_cortex-a72`, `aarch64_cortex-a76`: Raspberry Pi 4 and 5
- `aarch64_generic`: Rockchip (NanoPi R2S to R6S), ARM virtual machines
- `arm_cortex-a7_neon-vfpv4`: Qualcomm IPQ40xx
- `arm_cortex-a9_vfpv3-d16`: Marvell Armada (Linksys WRT, Turris Omnia)
- `arm_cortex-a15_neon-vfpv4`: Qualcomm IPQ806x (Netgear R7800)
- `mips_24kc`: Atheros/Qualcomm ath79 (many TP-Link routers)
- `mipsel_24kc`: MediaTek MT7621 and MT76x8
- `x86_64`: PCs and virtual machines
