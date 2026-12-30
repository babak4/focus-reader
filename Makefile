.PHONY: help project build debug install uninstall test lint format hooks check
.NOTPARALLEL:

INSTALL_DIR ?= /Applications
APP = $(INSTALL_DIR)/FocusReader.app
SWIFT_PATHS = App ReaderCore/Sources ReaderCore/Tests ReaderCore/Package.swift scripts/make-icon.swift
XCODEBUILD = xcodebuild -project FocusReader.xcodeproj -scheme FocusReader -derivedDataPath build -quiet
# Set here so that a FILTER in the environment cannot narrow the tests; `make test FILTER=x` still does.
FILTER =
# Where Xcode keeps the app's package pins. Without the file it writes them into ReaderCore's, which
# `make test` then writes back, so the two never agree.
APP_PINS = FocusReader.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
# Replacing or removing an app while it runs can crash it.
not_running = @if /usr/sbin/lsof -a -d txt -t "$(APP)/Contents/MacOS/FocusReader" >/dev/null 2>&1; then \
	echo "Focus Reader is running from $(INSTALL_DIR). Quit it, then try again." >&2; exit 1; fi

help:
	@echo 'make build      Release build'
	@echo 'make debug      Debug build'
	@echo 'make install    build and copy to /Applications (or INSTALL_DIR=folder)'
	@echo 'make uninstall  remove the installed app (or INSTALL_DIR=folder)'
	@echo 'make test       unit tests (or FILTER=Suite or Suite/test)'
	@echo 'make lint       check the formatting'
	@echo 'make format     fix the formatting'
	@echo 'make check      lint, test and debug'
	@echo 'make project    generate the Xcode project'
	@echo 'make hooks      turn on the pre-commit hook'

project:
	@command -v xcodegen >/dev/null || { echo 'xcodegen is missing: brew install xcodegen' >&2; exit 1; }
	xcodegen generate --quiet
	@mkdir -p $(dir $(APP_PINS))
	@test $(APP_PINS) -nt ReaderCore/Package.resolved || cp ReaderCore/Package.resolved $(APP_PINS)

build: project
	$(XCODEBUILD) -configuration Release build

debug: project
	$(XCODEBUILD) -configuration Debug build

install: build
	@test -d "$(INSTALL_DIR)" || { echo "No such folder: $(INSTALL_DIR)" >&2; exit 1; }
	$(not_running)
	rm -rf "$(APP)"
	ditto build/Build/Products/Release/FocusReader.app "$(APP)"

uninstall:
	$(not_running)
	rm -rf "$(APP)"
	@echo 'Your settings and places, and any Kokoro voices, remain in ~/Library/Application Support/FocusReader'

test:
	swift test --package-path ReaderCore $(if $(FILTER),--filter "$(FILTER)")

lint:
	swift format lint --strict --recursive $(SWIFT_PATHS)

format:
	swift format --in-place --recursive $(SWIFT_PATHS)

hooks:
	git config core.hooksPath .githooks

check: lint test debug
