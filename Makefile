# zig-sdl3 v0.2.5 requires Zig 0.17.0. System zig is 0.16.0 and cannot build this package.
ZIG_VERSION ?= 0.17.0
ZIG_TARGET ?= x86_64-linux
ZIG_NAME := zig-$(ZIG_TARGET)-$(ZIG_VERSION)
ZIG_DIR ?= $(HOME)/.local/zig
ZIG ?= $(ZIG_DIR)/$(ZIG_NAME)/zig
ZIG_URL ?= https://ziglang.org/download/$(ZIG_VERSION)/$(ZIG_NAME).tar.xz

.PHONY: all build run test clean version ensure-zig fetch-zig

all: build

# Download and extract Zig when $(ZIG) is missing. `make fetch-zig` always re-downloads.
ensure-zig:
	@if [ ! -x "$(ZIG)" ]; then $(MAKE) fetch-zig; fi

fetch-zig:
	mkdir -p "$(ZIG_DIR)"
	curl -fL --retry 3 -o "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" "$(ZIG_URL)"
	rm -rf "$(ZIG_DIR)/$(ZIG_NAME)"
	tar -xJf "$(ZIG_DIR)/$(ZIG_NAME).tar.xz" -C "$(ZIG_DIR)"
	rm -f "$(ZIG_DIR)/$(ZIG_NAME).tar.xz"
	test -x "$(ZIG)"
	"$(ZIG)" version

build: ensure-zig
	$(ZIG) build

run: ensure-zig
	$(ZIG) build run

test: ensure-zig
	$(ZIG) build test

clean:
	@if [ -x "$(ZIG)" ]; then $(ZIG) build uninstall; fi
	rm -rf zig-out .zig-cache

version: ensure-zig
	$(ZIG) version
