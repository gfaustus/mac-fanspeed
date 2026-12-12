.PHONY: build test app dmg install uninstall clean

INSTALL_DIR ?= /Applications

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh

dmg: app
	./scripts/build-dmg.sh

install: app
	rm -rf "$(INSTALL_DIR)/FanSpeed.app"
	cp -R "dist/FanSpeed.app" "$(INSTALL_DIR)/FanSpeed.app"
	rm -rf "$(HOME)/Applications/FanSpeed.app"
	@echo "Installed $(INSTALL_DIR)/FanSpeed.app"

uninstall:
	rm -rf "$(INSTALL_DIR)/FanSpeed.app" "$(HOME)/Applications/FanSpeed.app"

clean:
	rm -rf .build dist
