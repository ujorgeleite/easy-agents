# EasyAgents: build, install and manage the menu bar app and its Claude Code hooks.
# Run `make` (or `make help`) to list the commands.

APP_NAME    := EasyAgents
VERSION     := 1.0.0
BUNDLE_ID   := dev.easyagents.EasyAgents
INSTALL_DIR ?= $(HOME)/Applications
APP_PATH    := $(INSTALL_DIR)/$(APP_NAME).app
DIST_APP    := dist/$(APP_NAME).app
BINARY      := .build/release/$(APP_NAME)
# The system Python keeps the same path across updates, so the hooks keep working.
PYTHON      ?= $(shell test -x /usr/bin/python3 && echo /usr/bin/python3 || command -v python3)
AGENT_PLIST := $(HOME)/Library/LaunchAgents/$(BUNDLE_ID).plist

.DEFAULT_GOAL := help
.PHONY: help install uninstall update build test app hooks unhooks run stop restart dev status events autostart no-autostart clean

help: ## Show this help
	@awk 'BEGIN {FS = ":.*## "; printf "\nEasyAgents $(VERSION)\n\nUsage: make <command>\n\n"} /^[a-zA-Z_-]+:.*## / {printf "  \033[36m%-13s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo

install: hooks app ## Install the hooks and the app in ~/Applications, then start it
	@$(MAKE) --no-print-directory stop
	@mkdir -p "$(INSTALL_DIR)"
	@rm -rf "$(APP_PATH)"
	@cp -R "$(DIST_APP)" "$(APP_PATH)"
	@open "$(APP_PATH)"
	@echo "✓ $(APP_NAME) $(VERSION) installed in $(APP_PATH) and running. Look for the icon in the menu bar."

update: ## Pull the latest code and reinstall
	git pull --ff-only
	@$(MAKE) --no-print-directory install

uninstall: stop no-autostart unhooks ## Remove the app, the hooks and the login item (keeps ~/.fila)
	@rm -rf "$(APP_PATH)"
	@echo "✓ $(APP_NAME) removed. Collected data is still in ~/.fila (delete it with: rm -rf ~/.fila)"

build: ## Build the release binary
	swift build -c release

test: ## Run the unit tests (needs Xcode)
	swift test

app: build ## Package dist/EasyAgents.app (menu bar only, ad-hoc signed)
	@rm -rf "$(DIST_APP)"
	@mkdir -p "$(DIST_APP)/Contents/MacOS" "$(DIST_APP)/Contents/Resources"
	@cp "$(BINARY)" "$(DIST_APP)/Contents/MacOS/$(APP_NAME)"
	@cp packaging/Info.plist "$(DIST_APP)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy \
	  -c "Set :CFBundleShortVersionString $(VERSION)" \
	  -c "Set :CFBundleVersion $(VERSION)" \
	  -c "Set :CFBundleIdentifier $(BUNDLE_ID)" \
	  "$(DIST_APP)/Contents/Info.plist"
	@codesign --force --sign - "$(DIST_APP)" >/dev/null 2>&1 || echo "! codesign failed; the app still runs on this Mac"
	@echo "✓ Packaged $(DIST_APP)"

hooks: ## Install the Claude Code hooks (backs up ~/.claude/settings.json)
	@$(PYTHON) probe/install.py

unhooks: ## Remove only the EasyAgents hooks
	@$(PYTHON) probe/install.py --uninstall

run: ## Start the installed app
	@open "$(APP_PATH)"

stop: ## Quit the app
	@pkill -x $(APP_NAME) >/dev/null 2>&1 || true

restart: stop run ## Restart the installed app

dev: build stop ## Build and run straight from .build (for development)
	@nohup "$(BINARY)" >/dev/null 2>&1 &
	@echo "✓ Running $(BINARY)"

status: ## Print the queue in the terminal, with the reason for each session
	@$(PYTHON) probe/fila_status.py -v

events: ## Print the last 30 hook events
	@$(PYTHON) probe/fila_status.py --events 30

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

clean: ## Remove build output
	swift package clean
	rm -rf dist
