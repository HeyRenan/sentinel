.PHONY: check lint test build install clean

TMP_DIR := $(CURDIR)/.tmp
SWIFT_MODULE_CACHE ?= $(TMP_DIR)/swift-module-cache
SWIFT_TEST_SOURCES := $(shell find app/Sources/Domain app/Sources/Services app/Sources/Engine -name '*.swift' | sort)
SWIFT_BIN := $(TMP_DIR)/sentinel-swift-tests

check: lint test

lint:
	/usr/bin/plutil -lint app/Info.plist
	bash -n scripts/*.sh

test:
	mkdir -p "$(SWIFT_MODULE_CACHE)"
	swiftc -parse-as-library -warnings-as-errors \
		-module-cache-path "$(SWIFT_MODULE_CACHE)" \
		$(SWIFT_TEST_SOURCES) tests/swift_tests.swift \
		-o "$(SWIFT_BIN)" \
		-framework AppKit -framework CryptoKit -framework LocalAuthentication -framework Security -framework UserNotifications
	"$(SWIFT_BIN)"
	rm -f "$(SWIFT_BIN)"

build:
	./scripts/build-ui.sh

install:
	./scripts/install.sh

clean:
	rm -rf Sentinel.app "$(TMP_DIR)"
