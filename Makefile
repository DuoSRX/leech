BLOOD ?= $(or $(shell command -v blood),$(HOME)/.blood/bin/blood)
SIGN_IDENTITY ?= -
NOTARIZE ?= 0
APP_VERSION ?=
APP_BUILD ?=
APP := dist/Transfuse.app
BIN := $(APP)/Contents/MacOS
SOURCES := $(shell find crates -name '*.blood' -o -name '*.c' -o -name '*.m') workspace.blood package.lock

.PHONY: FORCE all build daemon package run demo check test lint wasm verify-offline media clean
all: build
build: $(APP)/Contents/_CodeSignature/CodeResources

daemon: .build/transfuse-daemon

.build/transfuse-daemon: $(SOURCES)
	mkdir -p .build
	$(BLOOD) build transfuse.daemon.main --release -o $@
	@touch -c $@

.build/Transfuse: $(SOURCES)
	mkdir -p .build
	$(BLOOD) build transfuse.app.main --release -o $@
	@touch -c $@

.build/Transfuse.icns: resources/icon-1024.png Makefile
	rm -rf .build/Transfuse.iconset
	mkdir -p .build/Transfuse.iconset
	@set -e; for n in 16 32 128 256 512; do \
		sips -z $$n $$n resources/icon-1024.png --out .build/Transfuse.iconset/icon_$${n}x$${n}.png >/dev/null; \
		double=$$((n*2)); \
		sips -z $$double $$double resources/icon-1024.png --out .build/Transfuse.iconset/icon_$${n}x$${n}@2x.png >/dev/null; \
	done
	iconutil -c icns .build/Transfuse.iconset -o $@

.build/sign-identity: FORCE
	@mkdir -p .build
	@printf '%s\n%s\n%s\n' "$(SIGN_IDENTITY)" "$(APP_VERSION)" "$(APP_BUILD)" > "$@.tmp"; \
	if cmp -s "$@.tmp" "$@"; then rm "$@.tmp"; else mv "$@.tmp" "$@"; fi

$(APP)/Contents/_CodeSignature/CodeResources: .build/Transfuse .build/Transfuse.icns resources/Info.plist web/index.html web/deck.js Makefile .build/sign-identity
	@set -eu; mkdir -p "$(dir $(APP))"; stage=$$(mktemp -d "$(dir $(APP)).transfuse.XXXXXX"); \
	trap 'rm -rf "$$stage"' EXIT; \
	app="$$stage/Transfuse.app"; bin="$$app/Contents/MacOS"; \
	mkdir -p "$$bin" "$$app/Contents/Resources/web"; \
	cp resources/Info.plist "$$app/Contents/Info.plist"; \
	if test -n "$(APP_VERSION)"; then /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(APP_VERSION)" "$$app/Contents/Info.plist"; fi; \
	if test -n "$(APP_BUILD)"; then /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(APP_BUILD)" "$$app/Contents/Info.plist"; fi; \
	plutil -lint "$$app/Contents/Info.plist"; \
	cp .build/Transfuse.icns "$$app/Contents/Resources/Transfuse.icns"; \
	cp web/index.html web/deck.js "$$app/Contents/Resources/web/"; \
	if test -f web/transfuse.wasm; then cp web/transfuse.wasm "$$app/Contents/Resources/web/"; fi; \
	install -m 755 .build/Transfuse "$$bin/Transfuse"; \
	if test "$(SIGN_IDENTITY)" = "-"; then \
		codesign --force --sign - "$$app"; \
	else \
		codesign --force --options runtime --timestamp --sign "$(SIGN_IDENTITY)" "$$app"; \
	fi; \
	codesign --verify --strict --deep "$$app"; \
	if test -e "$(APP)" || test -L "$(APP)"; then mv "$(APP)" "$$stage/previous.app"; fi; \
	if ! mv "$$app" "$(APP)"; then \
		if test -e "$$stage/previous.app" || test -L "$$stage/previous.app"; then mv "$$stage/previous.app" "$(APP)" || { trap - EXIT; exit 1; }; fi; exit 1; \
	fi
	@echo "Built $(APP)"

package: build
	@APP="$(APP)" SIGN_IDENTITY="$(SIGN_IDENTITY)" NOTARIZE="$(NOTARIZE)" scripts/package.sh

wasm:
	./web/build-wasm.sh

run: build
	open $(APP)

demo: build
	open -n $(APP) --args --mock

check:
	$(BLOOD) check

lint: check
	$(BLOOD) lint crates/transfuse_core crates/transfuse_proto crates/transfuse_engine crates/transfuse_ui crates/transfuse_preview crates/transfuse_app crates/transfuse_wasm crates/transfuse_daemon

test: check
	$(BLOOD) test --release

verify-offline: lint
	$(BLOOD) test
	$(BLOOD) test --release
	$(BLOOD) test --release --asan crates/transfuse_engine crates/transfuse_app

media: .build/Transfuse
	@command -v ffmpeg >/dev/null || { echo "Install FFmpeg to encode docs media."; exit 1; }
	@set -eu; frames=$$(mktemp -d .build/demo-frames.XXXXXX); \
	trap 'rm -rf "$$frames"' EXIT; \
	.build/Transfuse --record-demo "$$frames" --width 1440 --height 900 --scale 1; \
	ffmpeg -nostdin -v error -y -framerate 24 -i "$$frames/frame-%03d.png" \
		-an -c:v libx264 -pix_fmt yuv420p -crf 20 -movflags +faststart \
		-metadata title="Transfuse — BitTorrent client & Wasm seedbox deck in Blood" docs/transfuse-demo.mp4; \
	ffmpeg -nostdin -v error -y -i docs/transfuse-demo.mp4 -an \
		-vf 'fps=12,scale=1024:640:flags=lanczos' -c:v libwebp -loop 0 -lossless 0 -q:v 62 -compression_level 6 docs/preview.webp

clean:
	rm -rf .build dist/Transfuse.app dist/Transfuse-macOS-arm64.zip dist/Transfuse-macOS-arm64.dmg dist/SHA256SUMS
