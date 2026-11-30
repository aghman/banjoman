# Banjoman — Build & Run
# Requires Xcode 16+ (swift build alone won't work — SwiftUI macros need Xcode)

DERIVED   ?= .build/derivedData
PRODUCTS  := $(DERIVED)/Build/Products/Debug
BINARY    := $(PRODUCTS)/Banjoman
SCHEME    := Banjoman
DEST      := 'platform=macOS'
XCBUILD   := xcodebuild -scheme $(SCHEME) -configuration Debug -derivedDataPath $(DERIVED) -destination $(DEST)

.PHONY: build run clean app test deps nuke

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
	@echo '<?xml version="1.0" encoding="UTF-8"?>'              > $(PLIST)
	@echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' >> $(PLIST)
	@echo '<plist version="1.0">'                               >> $(PLIST)
	@echo '<dict>'                                               >> $(PLIST)
	@echo '    <key>CFBundleExecutable</key>'                    >> $(PLIST)
	@echo '    <string>Banjoman</string>'                        >> $(PLIST)
	@echo '    <key>CFBundleIdentifier</key>'                    >> $(PLIST)
	@echo '    <string>com.banjoman.app</string>'                >> $(PLIST)
	@echo '    <key>CFBundleName</key>'                          >> $(PLIST)
	@echo '    <string>Banjoman</string>'                        >> $(PLIST)
	@echo '    <key>CFBundleVersion</key>'                       >> $(PLIST)
	@echo '    <string>1</string>'                               >> $(PLIST)
	@echo '    <key>CFBundleShortVersionString</key>'            >> $(PLIST)
	@echo '    <string>0.1.0</string>'                           >> $(PLIST)
	@echo '    <key>LSMinimumSystemVersion</key>'                >> $(PLIST)
	@echo '    <string>14.0</string>'                            >> $(PLIST)
	@echo '    <key>NSHighResolutionCapable</key>'               >> $(PLIST)
	@echo '    <true/>'                                          >> $(PLIST)
	@echo '    <key>NSMicrophoneUsageDescription</key>'          >> $(PLIST)
	@echo '    <string>Banjoman needs microphone access for the tuner.</string>' >> $(PLIST)
	@echo '</dict>'                                              >> $(PLIST)
	@echo '</plist>'                                             >> $(PLIST)
	@echo "✅ $(APP_NAME) created"
	@echo "   open $(APP_DIR)"