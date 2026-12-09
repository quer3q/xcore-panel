# AGENTS.md

Signed OpenWrt apk feed and LuCI page for xray-core tproxy with FakeDNS. README.md has the user docs.

## Layout

- `build.sh`: the whole package. It downloads xray-core `v$PKG_VERSION` for the arch and checks its hash, downloads Loyalsoldier's `geoip.dat` and `geosite.dat` and checks them against their `.sha256sum`, stages them with `root/` under `/usr/share/xcore-panel/`, writes OpenWrt's `lib/apk/packages/xcore-panel.{list,conffiles,conffiles_static}` and the lifecycle scripts (as the SDK's `include/package-pack.mk` does), then runs `apk mkpkg`. `sh build.sh fetch <arch> <dir>` only downloads the files (tests use it).
- `root/`: what lands on the router as it is. The init script, `/etc/config/xcore-panel`, the nft tproxy rules, the ucode config generator, the rpcd ucode object, the LuCI views and css, the ACL and the menu.
- `tests/`: `make test` runs `tests/run.sh` in a stock OpenWrt container. `tests/ui/` holds the LuCI fixture, `serve.sh` (boots LuCI in a container on :8080) and `shots.mjs` (puppeteer checks and screenshots). `tests/.cache/` is gitignored.
- `Makefile`: `make apk ARCH=<arch>`, `make test`, `make ui`, `make bundle`.
- `docs/`: the two screenshots the README shows. No other files.
- `.github/workflows/release.yml`: `check` (daily upstream check on XTLS/Xray-core, rewrites the `PKG_` lines in build.sh, pushes main + tag; a manual run with no upstream update tags main's current version; an existing tag means do nothing, never overwrite) → `build` (build.sh per arch in Alpine, signs `packages-<arch>.adb`, installs on stock `openwrt/rootfs` for `TEST_ARCHES`) → `publish` (GitHub release, Latest).

## Rules

- **Never build xray-core from source or use the OpenWrt SDK.** Repack upstream's prebuilt static binaries only.
- The package version is the xray-core stable version. A panel-only change bumps `PKG_RELEASE` in build.sh, and a manual workflow run releases it.
- The seven lines `PKG_VERSION=`, `PKG_RELEASE=`, `PKG_HASH_ARM64=`, `PKG_HASH_ARM32=`, `PKG_HASH_MIPS32=`, `PKG_HASH_MIPS32LE=` and `PKG_HASH_X86_64=` at the top of build.sh are rewritten by CI with sed. Keep that exact format.
- Dependencies come only from stock OpenWrt feeds. Bundle xray-core and the geodata; do not depend on `xray-core` or `v2ray-*`. Add a dependency only for something the panel's own code calls.
- Release assets are flat, so everything is per arch: `xcore-panel-<ver>-r<rel>-<arch>.apk` and `packages-<arch>.adb`. The published index uses an absolute `--pkgname-spec` pointing at `releases/download/v<ver>/`, so routers with a cached index survive a new Latest.
- Arches: 10 in `ARCHES` (4 aarch64, 3 arm Cortex-A, 2 mips, x86_64). New arch = `ARCHES` in the workflow + a `case` row in build.sh that maps it to an xray asset. The mips builds use xray's soft-float binary. mips has no emulator in binfmt, so it is not in `TEST_ARCHES`.
- Signing key: secrets `APK_SIGNING_KEY` / `APK_PUBLIC_KEY` (ECDSA P-256 PEM; usign keys don't work with apk v3). Make a pair once:

  ```sh
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve -out apk-signing.pem
  openssl pkey -in apk-signing.pem -pubout -out xcore-panel.pem
  ```

  Keep `ec_param_enc:named_curve`: macOS LibreSSL otherwise writes explicit curve parameters, which Alpine's apk accepts but OpenWrt's apk rejects as an UNTRUSTED signature.

  Put the private key in `APK_SIGNING_KEY` and the public one in `APK_PUBLIC_KEY`, under Secrets and variables, Actions. Secrets go only to the check and sign steps. Never write them to the host or commit them.
- Privacy: examples and fixtures use `example.com`/`example.org`, `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` and all-zero UUIDs. Tests may also use well-known public addresses (8.8.8.8, a Telegram IP for geoip lookups). No real subscription URLs, server addresses, node or provider names, LAN details or MACs.
- Naming: `xcore-panel` everywhere (package, service, UCI config, paths), nft tables with underscores (`xcore_panel`, `xcore_panel_ks`), and the LuCI menu title `Xcore-panel`.
- Don't commit or push unless the user asks.

## Test locally (Docker)

```sh
make test
make apk ARCH=aarch64_generic
make ui
```

`make test` boots the package files in `openwrt/rootfs:aarch64_generic-v25.12.5` (runs natively on Apple Silicon) and can take several minutes. `make apk` writes `dist/xcore-panel-<ver>-r<rel>-<arch>.apk`; install it in that image with `apk add --allow-untrusted`, and `/usr/share/xcore-panel/bin/xray version` must run. `make ui` serves LuCI on http://localhost:8080 (root, empty password) and runs the screenshot script; remove the container afterwards with `docker rm -f xcore-panel-ui`. Delete `dist/` when done.
