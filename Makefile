# zig-sdl3 v0.2.5 needs Zig 0.17.0 or newer; the system zig is 0.17.1 and works.
# `make fetch-zig` installs a pinned toolchain for hosts with an older zig, then
# build with `make build ZIG="$(ZIG_DIR)/$(ZIG_NAME)/zig"`.
ZIG_VERSION ?= 0.17.0
ZIG_TARGET ?= x86_64-linux
ZIG_NAME := zig-$(ZIG_TARGET)-$(ZIG_VERSION)
ZIG_DIR ?= $(HOME)/.local/zig
ZIG ?= zig
ZIG_URL ?= https://ziglang.org/download/$(ZIG_VERSION)/$(ZIG_NAME).tar.xz
PROBE := zig-out/bin/sdl3-probe
CUBE := zig-out/bin/sdl3-cube

.PHONY: all build build-system run probe capture multitouch multitouch-wayland cube cube-test test clean fetch-zig version

all: build

# SDL is compiled from the vendored source: self-contained, no distro SDL needed.
build:
	$(ZIG) build

# Link the distro libSDL3 instead: seconds instead of a full C build.
build-system:
	$(ZIG) build -fsys=sdl

run: build
	$(ZIG) build run

# Full capability report: versions, drivers, displays, wayland objects, touch devices.
probe: build
	$(PROBE)

# Wayland window plus live touch, pen, and gesture logging for 20s.
capture: build
	$(PROBE) --capture 20

# Multitouch proof through SDL's own evdev backend and a uinput touchscreen.
# The evdev backend grabs input devices, so keyboard and mouse pause while it runs.
multitouch: build
	scripts/multitouch-test.sh evdev 12 5

# Same harness against the Wayland backend: KWin has to map the touchscreen,
# so this path only lights up with real fingers on a mapped screen.
multitouch-wayland: build
	scripts/multitouch-test.sh wayland 20 5

# Touch cube window: one finger rotates, two fingers twist and zoom, and every
# contact gets a ring far wider than a fingertip. --log prints the gesture state.
cube: build
	$(CUBE) --log

# Scripted multitouch proof for the cube: a uinput touchscreen feeds five
# contacts through SDL's evdev backend, so keyboard and mouse pause while it runs.
cube-test: build
	scripts/cube-test.sh evdev 18 5

test:
	$(ZIG) build test

fetch-zig:
	mkdir -p "$(ZIG_DIR)"
	curl -fL --retry 3 -o "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" "$(ZIG_URL)"
	rm -rf "$(ZIG_DIR)/$(ZIG_NAME)"
	tar -xJf "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" -C "$(ZIG_DIR)"
	rm -f "$(ZIG_DIR)/$(ZIG_NAME).tar.xz"
	test -x "$(ZIG_DIR)/$(ZIG_NAME)/zig"
	"$(ZIG_DIR)/$(ZIG_NAME)/zig" version

version:
	$(ZIG) version

clean:
	-$(ZIG) build uninstall
	rm -rf zig-out .zig-cache
