IMG = openwrt/rootfs:aarch64_generic-v25.12.5
ARCH ?= aarch64_generic
ALPINE = alpine:3.24

.PHONY: apk test ui bundle

apk:
	docker run --rm -v "$$PWD:/w" -w /w $(ALPINE) sh build.sh $(ARCH) dist

# The bundled core and geodata the tests and `make ui` use (aarch64, like the test image).
bundle:
	[ -s tests/.cache/bundle/xray ] || docker run --rm -v "$$PWD:/w" -w /w $(ALPINE) sh build.sh fetch aarch64_generic tests/.cache/bundle

test: bundle
	docker run --rm --cap-add NET_ADMIN -v "$$PWD:/w" -w /w $(IMG) sh tests/run.sh

ui: bundle
	sh tests/ui/serve.sh
	node tests/ui/shots.mjs
