# Banjoman — Build & Run
# Requires Xcode 16+ (swift build alone won't work — SwiftUI macros need Xcode)

DERIVED   ?= .build/derivedData
CONFIG    ?= Debug
PRODUCTS  := $(DERIVED)/Build/Products/$(CONFIG)
BINARY    := $(PRODUCTS)/Banjoman
SCHEME    := Banjoman
DEST      := 'platform=macOS'
XCBUILD   := xcodebuild -scheme $(SCHEME) -configuration $(CONFIG) -derivedDataPath $(DERIVED) -destination $(DEST)
VERSION   ?= 0.1.0
BUILD_NUM ?= 1
BUNDLE_ID ?= com.banjoman.app


.PHONY: build run clean app test deps nuke package dmg release notarize

# ═══════════════════════════════════════════════════
# Build the app binary
# ═══════════════════════════════════════════════════
build:
	@echo "🔨 Building Banjoman…"
	$(XCBUILD) build

# ═══════════════════════════════════════════════════
# Run the BanjomanTests suite
# ═══════════════════════════════════════════════════
test:
	@echo "🧪 Running BanjomanTests…"
	$(XCBUILD) test

# ═══════════════════════════════════════════════════
# CI pipeline — matches .github/workflows/ci.yml
# ═══════════════════════════════════════════════════
ci:
	$(MAKE) build DERIVED=.build/ci
	$(MAKE) test DERIVED=.build/ci

# ═══════════════════════════════════════════════════
# Build then launch the app
# ═══════════════════════════════════════════════════
run: build
	@echo "🚀 Launching Banjoman…"
	open $(BINARY)

# ═══════════════════════════════════════════════════
# Open in Xcode.app
# ═══════════════════════════════════════════════════
xcode:
	open Package.swift

# ═══════════════════════════════════════════════════
# Resolve package dependencies only
# ═══════════════════════════════════════════════════
deps:
	@echo "📦 Resolving dependencies…"
	swift package resolve

# ═══════════════════════════════════════════════════
# Clean build artifacts, keep resolved deps
# ═══════════════════════════════════════════════════
clean:
	@echo "🧹 Cleaning build artifacts…"
	rm -rf $(DERIVED)

# ═══════════════════════════════════════════════════
# Nuke everything: derived data + .build + Package.resolved
# ═══════════════════════════════════════════════════
nuke:
	@echo "💣 Nuking all build state…"
	rm -rf $(DERIVED) .build Package.resolved

# ═══════════════════════════════════════════════════
# Create a proper .app bundle around the binary
# ═══════════════════════════════════════════════════
APP_NAME  := Banjoman.app
APP_DIR   := $(PRODUCTS)/$(APP_NAME)
PLIST     := $(APP_DIR)/Contents/Info.plist

app: build
	@echo "📦 Creating $(APP_NAME)…"
	rm -rf $(APP_DIR)
	mkdir -p $(APP_DIR)/Contents/MacOS
	cp $(BINARY) $(APP_DIR)/Contents/MacOS/Banjoman
	mkdir -p $(APP_DIR)/Contents/Resources
	cp -f Banjoman/Resources/AppIcon.icns $(APP_DIR)/Contents/Resources/AppIcon.icns
	cp -rf $(PRODUCTS)/Banjoman_Banjoman.bundle $(APP_DIR)/Contents/Resources/
	@echo '<?xml version="1.0" encoding="UTF-8"?>'              > $(PLIST)
	@echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' >> $(PLIST)
	@echo '<plist version="1.0">'                               >> $(PLIST)
	@echo '<dict>'                                               >> $(PLIST)
	@echo '    <key>CFBundleExecutable</key>'                    >> $(PLIST)
	@echo '    <string>Banjoman</string>'                        >> $(PLIST)
	@echo '    <key>CFBundleIdentifier</key>'                    >> $(PLIST)
	@echo '    <string>$(BUNDLE_ID)</string>'                >> $(PLIST)
	@echo '    <key>CFBundleName</key>'                          >> $(PLIST)
	@echo '    <string>Banjoman</string>'                        >> $(PLIST)
	@echo '    <key>CFBundleVersion</key>'                       >> $(PLIST)
	@echo '    <string>$(BUILD_NUM)</string>'                               >> $(PLIST)
	@echo '    <key>CFBundleShortVersionString</key>'            >> $(PLIST)
	@echo '    <string>$(VERSION)</string>'                           >> $(PLIST)
	@echo '    <key>LSMinimumSystemVersion</key>'                >> $(PLIST)
	@echo '    <string>14.0</string>'                            >> $(PLIST)
	@echo '    <key>NSHighResolutionCapable</key>'               >> $(PLIST)
	@echo '    <true/>'                                          >> $(PLIST)
	@echo '    <key>NSMicrophoneUsageDescription</key>'          >> $(PLIST)
	@echo '    <string>Banjoman needs microphone access for the tuner.</string>' >> $(PLIST)
	@echo '    <key>CFBundleIconFile</key>'                      >> $(PLIST)
	@echo '    <string>AppIcon</string>'                        >> $(PLIST)
	@echo '    <key>CFBundlePackageType</key>'                   >> $(PLIST)
	@echo '    <string>APPL</string>'                           >> $(PLIST)
	@echo '</dict>'                                              >> $(PLIST)
	@echo '</plist>'                                             >> $(PLIST)
	@echo "✅ $(APP_NAME) created"
	@echo "   open $(APP_DIR)"

# ═══════════════════════════════════════════════════
# Release packaging: versioning, signing, notarization, dmg
# ═══════════════════════════════════════════════════
VERSION   ?= 0.1.0
BUILD_NUM ?= 1
BUNDLE_ID ?= com.banjoman.app
SIGN_IDENTITY ?= -
NOTARIZE_KEYCHAIN ?= -
DMG_NAME := Banjoman-$(VERSION).dmg

package: app
	@echo "📦 Packaging $(APP_NAME) version $(VERSION)…"
	@codesign --force --deep --sign "$(SIGN_IDENTITY)" "$(APP_DIR)" && echo "   Code signing: $(SIGN_IDENTITY)" || (echo "   Code signing failed" && exit 1)
	@echo "   Notarization requires Apple credentials; run 'make notarize' to attempt"
	@echo "✅ Package ready at $(APP_DIR)"

notarize: package
	@if [ -z "$(NOTARIZE_KEYCHAIN)" ] || [ "$(NOTARIZE_KEYCHAIN)" = "-" ]; then echo "Notarization skipped: NOTARIZE_KEYCHAIN not set" && exit 1; fi
	@echo "Notarization step placeholder — requires Apple credentials and notarytool"
	@exit 1

dmg: package
	@echo "💿 Creating DMG $(DMG_NAME)…"
	@mkdir -p dist
	@hdiutil create -volname "Banjoman $(VERSION)" -srcfolder $(APP_DIR) -ov -format UDZO dist/$(DMG_NAME)
	@echo "✅ DMG created at dist/$(DMG_NAME)"

release:
	$(MAKE) build CONFIG=Release DERIVED=$(DERIVED)
	$(MAKE) package CONFIG=Release DERIVED=$(DERIVED)
	$(MAKE) dmg CONFIG=Release DERIVED=$(DERIVED)
	@echo "🚀 Release artifacts prepared"
