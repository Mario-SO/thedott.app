export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
DERIVED ?= build/DerivedData
XCB = xcodebuild -project Dott.xcodeproj -derivedDataPath $(DERIVED) -quiet

.PHONY: project mac run ios mac-cloud ios-cloud test kit-test cli install-cli clean
CLOUD = DOTT_CLOUDKIT=YES CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates

project:        ## Generate Dott.xcodeproj from project.yml
	@xcodegen generate --quiet

mac: project    ## Build build/DerivedData/.../Dott.app (macOS, debug, ad-hoc signed)
	@$(XCB) -scheme DottMac -configuration Debug -destination 'platform=macOS' build

run: mac        ## Build and launch the Mac app
	@open "$(DERIVED)/Build/Products/Debug/Dott.app"

ios: project    ## Build for the iPhone simulator
	@$(XCB) -scheme DottiOS -configuration Debug -destination 'generic/platform=iOS Simulator' build

mac-cloud: project ## Mac build with iCloud sync (needs the container + signing, docs/building.md)
	@$(XCB) -scheme DottMac -configuration Debug -destination 'platform=macOS' $(CLOUD) CODE_SIGN_ENTITLEMENTS=App/macOS/Dott.Cloud.entitlements build

ios-cloud: project ## iOS device build with iCloud sync
	@$(XCB) -scheme DottiOS -configuration Debug -destination 'generic/platform=iOS' $(CLOUD) CODE_SIGN_ENTITLEMENTS=App/iOS/Dott.Cloud.entitlements build

test: kit-test  ## All tests

kit-test:       ## DottKit tests (models, agent server, bridge)
	@cd Packages/DottKit && swift test

cli:            ## Build the dott CLI alone
	@cd Packages/DottKit && swift build --product dott

install-cli: mac ## Symlink the bundled dott CLI into /usr/local/bin
	ln -sf "$(CURDIR)/$(DERIVED)/Build/Products/Debug/Dott.app/Contents/Helpers/dott" /usr/local/bin/dott

clean:
	rm -rf build Dott.xcodeproj Packages/DottKit/.build
