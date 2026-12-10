# EasyAgents: build, install and manage the menu bar app and its Claude Code hooks.
# Run `make` (or `make help`) to list the commands.

APP_NAME    := EasyAgents
VERSION     := 1.2.0
BUNDLE_ID   := dev.easyagents.EasyAgents
# /Applications, like any other app. Falls back to ~/Applications when it is not writable.
INSTALL_DIR ?= $(shell test -w /Applications && echo /Applications || echo $(HOME)/Applications)
APP_PATH    := $(INSTALL_DIR)/$(APP_NAME).app
DIST_APP    := dist/$(APP_NAME).app
BINARY      := .build/release/$(APP_NAME)
# The system Python keeps the same path across updates, so the hooks keep working.
PYTHON      ?= $(shell test -x /usr/bin/python3 && echo /usr/bin/python3 || command -v python3)
AGENT_PLIST := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist
LSREGISTER  := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

.DEFAULT_GOAL := help
.PHONY: help install uninstall update build test app icons hooks unhooks run stop restart dev status events doctor send autostart no-autostart ios-sim ios-device clean

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "; printf "\nEasyAgents $(VERSION)\n\nUsage: make <command>\n\n"} /^[a-zA-Z_-]+:.*## / {printf "  \033[36m%-13s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo

install: hooks app ## Install the hooks and the app in /Applications, then start it
	@$(MAKE) --no-print-directory stop
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(APP_PATH)"
	@cp -R "$(DIST_APP)" "$(APP_PATH)"
	@# Replacing the app in place keeps the old icon in the cache: register it again.
	@touch "$(APP_PATH)"
	@$(LSREGISTER) -f "$(APP_PATH)" >/dev/null 2>&1 || true
	@# One copy only: remove one left in the other Applications folder by an older install.
	@for old in "/Applications/$(APP_NAME).app" "$(HOME)/Applications/$(APP_NAME).app"; do \
	  if [ "$$old" != "$(APP_PATH)" ] && [ -d "$$old" ]; then \
	    $(LSREGISTER) -u "$$old" >/dev/null 2>&1; rm -rf "$$old" && echo "✓ Removed the old copy in $$old"; fi; done
	@# Starting at login points at the app's path: follow the move.
	@if [ -f "$(AGENT_PLIST)" ] && ! grep -q "$(APP_PATH)" "$(AGENT_PLIST)"; then $(MAKE) --no-print-directory autostart; fi
	@open "$(APP_PATH)"
	@echo "✓ $(APP_NAME) $(VERSION) installed in $(APP_PATH) and running. Look for the icon in the menu bar."

update: ## Pull the latest code and reinstall
	git pull --ff-only
	@$(MAKE) --no-print-directory install

uninstall: stop no-autostart unhooks ## Remove the app, the hooks, the status line and the login item (keeps ~/.easy-agents)
	@rm -rf "$(APP_PATH)" "/Applications/$(APP_NAME).app" "$(HOME)/Applications/$(APP_NAME).app" 2>/dev/null || true
	@echo "✓ $(APP_NAME) removed. Collected data is still in ~/.easy-agents (delete it with: rm -rf ~/.easy-agents)"

build: ## Build the release binary
	swift build -c release

test: ## Run the unit tests (needs Xcode)
	swift test

app: build ## Package dist/EasyAgents.app (menu bar only, ad-hoc signed)
	@rm -rf "$(DIST_APP)"
	@mkdir -p "$(DIST_APP)/Contents/MacOS" "$(DIST_APP)/Contents/Resources"
	@cp "$(BINARY)" "$(DIST_APP)/Contents/MacOS/$(APP_NAME)"
	@cp packaging/Info.plist "$(DIST_APP)/Contents/Info.plist"
	@cp packaging/AppIcon.icns "$(DIST_APP)/Contents/Resources/AppIcon.icns"
	@/usr/libexec/PlistBuddy \
	  -c "Set :CFBundleShortVersionString $(VERSION)" \
	  -c "Set :CFBundleVersion $(VERSION)" \
	  -c "Set :CFBundleIdentifier $(BUNDLE_ID)" \
	  "$(DIST_APP)/Contents/Info.plist"
	@codesign --force --sign - "$(DIST_APP)" >/dev/null 2>&1 || echo "! codesign failed; the app still runs on this Mac"
	@echo "✓ Packaged $(DIST_APP)"

icons: ## Render the app icons and the docs images from the SwiftUI drawing of Meu querido
	@mkdir -p .build/tools
	swiftc -O -parse-as-library Sources/EasyAgents/Mascot.swift scripts/RenderIcons.swift -o .build/tools/render-icons
	.build/tools/render-icons .
	iconutil -c icns packaging/AppIcon.iconset -o packaging/AppIcon.icns
	@rm -rf packaging/AppIcon.iconset
	@echo "✓ Icons in packaging/AppIcon.icns, ios/…/AppIcon.appiconset and docs/assets"

hooks: ## Install the Claude Code hooks and status line (backs up ~/.claude/settings.json)
	@$(PYTHON) scripts/install.py

unhooks: ## Remove only the EasyAgents hooks and status line (restores yours)
	@$(PYTHON) scripts/install.py --uninstall

run: ## Start the installed app
	@open "$(APP_PATH)"

stop: ## Quit the app
	@pkill -x $(APP_NAME) >/dev/null 2>&1 || true

restart: stop run ## Restart the installed app

dev: build stop ## Build and run straight from .build (for development)
	@nohup "$(BINARY)" >/dev/null 2>&1 &
	@echo "✓ Running $(BINARY)"

status: ## Print the queue in the terminal, with the reason for each session
	@$(PYTHON) scripts/status.py -v

events: ## Print the last 30 hook events
	@$(PYTHON) scripts/status.py --events 30

doctor: ## Check that the hooks, the status line and the data are working
	@$(PYTHON) scripts/doctor.py

send: ## Message a session like the widget does: make send TO=<id prefix> MSG="text" (no TO lists them)
	@if [ -z "$(TO)" ]; then $(PYTHON) scripts/send.py --list; else $(PYTHON) scripts/send.py "$(TO)" "$(MSG)"; fi

autostart: ## Start EasyAgents when you log in
	@mkdir -p "$(dir $(AGENT_PLIST))"
	@sed -e "s|@LABEL@|$(BUNDLE_ID)|" -e "s|@APP_PATH@|$(APP_PATH)|" packaging/LaunchAgent.plist.in > "$(AGENT_PLIST)"
	@launchctl bootout gui/$$(id -u) "$(AGENT_PLIST)" >/dev/null 2>&1 || true
	@launchctl bootstrap gui/$$(id -u) "$(AGENT_PLIST)"
	@echo "✓ $(APP_NAME) will start at login."

no-autostart: ## Stop starting EasyAgents at login
	@launchctl bootout gui/$$(id -u) "$(AGENT_PLIST)" >/dev/null 2>&1 || true
	@rm -f "$(AGENT_PLIST)"
	@echo "✓ $(APP_NAME) will not start at login."

# ---------- iPhone companion (beta) ----------
IOS_PROJECT := ios/EasyAgentsPhone.xcodeproj
IOS_BUNDLE  ?= dev.easyagents.EasyAgentsPhone
IOS_BUILD   := .build/ios
# The first iPhone connected and paired with Xcode, unless DEVICE=<udid> is given.
DEVICE      ?= $(shell xcrun devicectl list devices 2>/dev/null | grep 'available (paired)' | grep -v simulated | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}|[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1)

ios-sim: ## Build the iPhone app for the simulator
	xcodebuild -project $(IOS_PROJECT) -scheme EasyAgentsPhone -destination 'generic/platform=iOS Simulator' -derivedDataPath $(IOS_BUILD) build | tail -1

ios-device: ## Build and install the iPhone app: make ios-device TEAM=<Apple team id> [DEVICE=<udid>] [IOS_BUNDLE=<id>]
	@test -n "$(TEAM)" || { echo "Set TEAM to your Apple development team id (Xcode › Settings › Accounts)"; exit 1; }
	@test -n "$(DEVICE)" || { echo "No iPhone found: connect it, unlock it and turn on Developer Mode"; exit 1; }
	xcodebuild -project $(IOS_PROJECT) -scheme EasyAgentsPhone -configuration Release \
	  -destination 'platform=iOS,id=$(DEVICE)' -derivedDataPath $(IOS_BUILD) -allowProvisioningUpdates \
	  DEVELOPMENT_TEAM=$(TEAM) PRODUCT_BUNDLE_IDENTIFIER=$(IOS_BUNDLE) build | tail -1
	xcrun devicectl device install app --device $(DEVICE) $(IOS_BUILD)/Build/Products/Release-iphoneos/EasyAgentsPhone.app
	@echo "✓ Installed. First time: on the iPhone, Settings › General › VPN & Device Management › trust your Apple ID."

clean: ## Remove build output
	swift package clean
	rm -rf dist .build/ios .build/tools
