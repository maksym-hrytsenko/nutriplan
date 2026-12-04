# NutriPlan. Needs ../pocket-kit next to this repository (and xcodegen for the standalone app).
#   make test      unit tests on the iOS Simulator
#   make app       build and run the standalone app in the simulator (ARGS="-nutriplanSeedDemo YES")
#   make device    build and install the standalone app on a connected iPhone
#   make strings   regenerate Localizable.strings from tools/strings.py
#   make icon      render the icon and logo from branding/*.svg
#   make key       build the Anthropic key from .env (ANTHROPIC_API_KEY) into the app (git-ignored)
SIM ?= iPhone 17
STANDALONE = Standalone/NutriPlanStandalone.xcodeproj
DERIVED = .build/standalone
APP = $(DERIVED)/Build/Products/Debug-iphonesimulator/NutriPlanApp.app
KEY_FILE = Sources/NutriPlan/Resources/Secrets/anthropic-api-key.txt
.PHONY: test app device project strings icon key

test:
	xcodebuild test -scheme nutriplan -destination 'platform=iOS Simulator,name=$(SIM)' -derivedDataPath .build/xcode -quiet
	python3 -m py_compile tools/strings.py

project:
	cd Standalone && xcodegen generate --quiet

app: project key
	xcodebuild -project $(STANDALONE) -scheme NutriPlanApp -destination 'platform=iOS Simulator,name=$(SIM)' -derivedDataPath $(DERIVED) -quiet build
	xcrun simctl boot "$(SIM)" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install "$(SIM)" $(APP)
	xcrun simctl launch "$(SIM)" $$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' $(APP)/Info.plist) $(ARGS)

# Free Apple ID: the standalone app takes one of the 3 personal app slots; inside Pocket it takes none.
device: project key
	@UDID=$$(xcrun devicectl list devices --hide-default-columns --columns udid --hide-headers 2>/dev/null | head -1 | tr -d ' '); \
	test -n "$$UDID" || (echo "No iPhone connected" && exit 1); \
	xcodebuild -project $(STANDALONE) -scheme NutriPlanApp -destination "platform=iOS,id=$$UDID" -derivedDataPath $(DERIVED) -allowProvisioningUpdates -quiet build && \
	xcrun devicectl device install app --device $$UDID $(DERIVED)/Build/Products/Debug-iphoneos/NutriPlanApp.app

strings:
	python3 tools/strings.py

icon:
	rsvg-convert -w 1024 -h 1024 branding/icon.svg -o branding/icon-1024.png
	rsvg-convert -w 1400 branding/logo.svg -o branding/logo.png
	cp branding/icon-1024.png Sources/NutriPlan/Resources/Media.xcassets/NutriPlanIcon.imageset/NutriPlanIcon.png
	cp branding/icon-1024.png Standalone/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png

# The key lives in the git-ignored .env; the app reads the copy in Resources/Secrets (also git-ignored).
# The Pocket hub must build NutriPlan from this working copy (apps.local.json: {"local": ["nutriplan"]}).
key:
	@mkdir -p $(dir $(KEY_FILE))
	@sed -n 's/^ANTHROPIC_API_KEY=//p' .env 2>/dev/null | tr -d "\"' \r" > $(KEY_FILE)
	@chmod 600 $(KEY_FILE)
	@if [ -s $(KEY_FILE) ]; then echo "key: built in"; else rm -f $(KEY_FILE); echo "key: no ANTHROPIC_API_KEY in .env, the app will run without Claude"; fi
