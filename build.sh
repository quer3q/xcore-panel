#!/bin/sh
# SPDX-License-Identifier: MIT
#
# Packs root/ plus xray-core and geodata, downloaded and hash-checked, into a per-arch
# OpenWrt apk. Needs apk-tools 3 and root, e.g.:
#   docker run --rm -v "$PWD:/w" -w /w alpine:3.24 sh build.sh aarch64_generic dist
# `sh build.sh fetch <arch> <dir>` only downloads the same files into <dir> (tests use it).
set -eu

PKG_VERSION=26.12.22
PKG_RELEASE=1
PKG_HASH_ARM64=8285bb6947cd549abdee391ec022860bdf1230a410b4fc57bd2ecbedbe9c4bd6
PKG_HASH_ARM32=e3cc6a228c80c19083cb5a4499d84c060bfa27f8273af22ef88a74ca0aa3cfe6
PKG_HASH_MIPS32=1f2791ba2e9be511a4f753f18c5ddaf38cf699954e419ed7a28c3c923e63f82c
PKG_HASH_MIPS32LE=006762e64a6d99670d2d60b2fd5533d0fb9db5ba8044ba4e738873c42ce64429
PKG_HASH_X86_64=70d9c5eaee8950b117c1a00ee118ae1e65d3bfd4217c7447a4b37b0cb9d7d34e
GEO_URL=https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download

# Puts xray, LICENSE, the asset name and the two .dat files, all verified, into $2 for OpenWrt arch $1.
fetch() {
	# The PKG_VERSION tag is also the xray-core version. Add an arch here and in release.yml ARCHES.
	case $1 in
		aarch64_*) asset=arm64-v8a hash=$PKG_HASH_ARM64 ;;
		arm_cortex-*) asset=arm32-v7a hash=$PKG_HASH_ARM32 ;;
		mips_24kc) asset=mips32 hash=$PKG_HASH_MIPS32 ;;
		mipsel_24kc) asset=mips32le hash=$PKG_HASH_MIPS32LE ;;
		x86_64) asset=64 hash=$PKG_HASH_X86_64 ;;
		*) echo "xcore-panel: no xray-core asset for $1" >&2; exit 1 ;;
	esac
	# mips userspace in OpenWrt is soft-float; update.uc picks the same member.
	case $asset in mips*) member=xray_softfloat ;; *) member=xray ;; esac
	d=$2
	mkdir -p "$d"
	wget -qO "$d/xray.zip" "https://github.com/XTLS/Xray-core/releases/download/v$PKG_VERSION/Xray-linux-$asset.zip"
	echo "$hash  $d/xray.zip" | sha256sum -c -
	unzip -oq "$d/xray.zip" "$member" LICENSE -d "$d"
	[ "$member" = xray ] || mv "$d/$member" "$d/xray"
	echo "$asset" > "$d/xray-asset"
	rm "$d/xray.zip"
	for n in geoip geosite; do
		wget -qO "$d/$n.dat" "$GEO_URL/$n.dat"
		wget -qO "$d/$n.dat.sha256sum" "$GEO_URL/$n.dat.sha256sum"
		(cd "$d" && sha256sum -c "$n.dat.sha256sum")
		rm "$d/$n.dat.sha256sum"
		touch "$d/$n.dat" # runtime picks the newer file by mtime
	done
}

if [ "${1:-}" = fetch ]; then fetch "$2" "$3"; exit; fi
arch=$1
out=${2:-dist}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
r=$work/root
s=$r/usr/share/xcore-panel
mkdir -p "$r"
cp -a root/. "$r/"
sed -i "s/@VERSION@/$PKG_VERSION-r$PKG_RELEASE/" "$r/www/luci-static/resources/xcore-panel/common.js"
mkdir -p "$r/lib/apk/packages" "$s/bin" "$s/geo"
fetch "$arch" "$work/dl"
cp "$work/dl/xray" "$s/bin/xray"
chmod 755 "$s/bin/xray"
cp "$work/dl/xray-asset" "$s/xray-asset"
cp "$work/dl/LICENSE" "$s/LICENSE.xray-core"
cp "$work/dl/geoip.dat" "$work/dl/geosite.dat" "$s/geo/"

# OpenWrt package metadata, as the SDK's package-pack.mk writes it.
p=$r/lib/apk/packages
(cd "$r" && find . -type f -o -type l | sed 's/^\.//' | sort) > "$work/list"
mv "$work/list" "$p/xcore-panel.list"
echo /etc/config/xcore-panel > "$p/xcore-panel.conffiles"
echo "/etc/config/xcore-panel $(sha256sum < "$r/etc/config/xcore-panel" | cut -d' ' -f1)" > "$p/xcore-panel.conffiles_static"
chown -R 0:0 "$r"

# default_postinst enables and starts /etc/init.d entries of the .list; default_prerm stops them.
body='[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="xcore-panel"'
printf '#!/bin/sh\n[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0\n%s\ndefault_postinst\n' "$body" > "$work/post-install"
{ printf '#!/bin/sh\nexport PKG_UPGRADE=1\n'; sed 1d "$work/post-install"; } > "$work/post-upgrade"
printf '#!/bin/sh\n%s\ndefault_prerm\n' "$body" > "$work/pre-deinstall"
# default_prerm stops the service, which arms the killswitch; the init script is gone afterwards
cat >> "$work/pre-deinstall" <<'EOS'
nft delete table inet xcore_panel_ks 2>/dev/null
/etc/init.d/xcore-panel unroute 2>/dev/null
nft delete table inet xcore_panel 2>/dev/null
if grep -q " # xcore-panel\$" /etc/crontabs/root 2>/dev/null; then
	sed -i "/ # xcore-panel\$/d" /etc/crontabs/root
	/etc/init.d/cron reload >/dev/null 2>&1
fi
EOS

mkdir -p "$out"
apk mkpkg \
	--info name:xcore-panel \
	--info "version:$PKG_VERSION-r$PKG_RELEASE" \
	--info "description:xray-core tproxy with FakeDNS and a LuCI page for routing rules, subscriptions and updates. Bundles xray-core and geodata." \
	--info "arch:$arch" \
	--info "license:MIT MPL-2.0" \
	--info origin:xcore-panel \
	--info url:https://github.com/quer3q/xcore-panel \
	--info maintainer:Quer3q \
	--info "depends:luci-base rpcd-mod-ucode ucode ucode-mod-fs ucode-mod-uci ucode-mod-ubus kmod-nft-tproxy kmod-nft-socket kmod-nft-nat curl unzip" \
	--script "post-install:$work/post-install" \
	--script "post-upgrade:$work/post-upgrade" \
	--script "pre-deinstall:$work/pre-deinstall" \
	--files "$r" \
	--output "$out/xcore-panel-$PKG_VERSION-r$PKG_RELEASE-$arch.apk"
