export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
DERIVED ?= build/DerivedData
XCB = xcodebuild -project Dott.xcodeproj -derivedDataPath $(DERIVED) -quiet

.PHONY: project mac run ios ipad test kit-test cli install-cli clean

project:        ## Generate Dott.xcodeproj from project.yml
	@xcodegen generate --quiet

mac: project    ## Build build/DerivedData/.../Dott.app (macOS, debug, ad-hoc signed)
	@$(XCB) -scheme DottMac -configuration Debug -destination 'platform=macOS' build

run: mac        ## Build and launch the Mac app
	@open "$(DERIVED)/Build/Products/Debug/Dott.app"

ios: project    ## Build for the iPhone simulator
	@$(XCB) -scheme DottiOS -configuration Debug -destination 'generic/platform=iOS Simulator' build

test: kit-test  ## All tests

kit-test:       ## DottKit tests (models, agent server, bridge)
	@cd Packages/DottKit && swift test

cli:            ## Build the dott CLI alone
	@cd Packages/DottKit && swift build --product dott

install-cli: mac ## Symlink the bundled dott CLI into /usr/local/bin
	ln -sf "$(CURDIR)/$(DERIVED)/Build/Products/Debug/Dott.app/Contents/MacOS/dott" /usr/local/bin/dott

clean:
	rm -rf build Dott.xcodeproj Packages/DottKit/.build
