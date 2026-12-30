# The same few commands for the whole repository. Each part can still be
# built on its own: see its AGENTS.md.
.PHONY: engine test mac run-mac

MAC := apps/macos
MAC_BUILD := $(MAC)/build/DerivedData

# ns for this machine, in zig-out/bin/.
engine:
	zig build

# Everything a Mac can test. The Windows app's tests run in CI.
test:
	zig build test --summary all
	swift test --package-path $(MAC)/Packages/NetScannerKit

# The Mac app, with the engine as it is now.
mac:
	$(MAC)/Scripts/build-engine.sh
	xcodebuild build -project $(MAC)/NetScanner.xcodeproj -scheme NetScanner \
		-configuration Debug -derivedDataPath $(MAC_BUILD) -quiet

run-mac: mac
	open $(MAC_BUILD)/Build/Products/Debug/NetScanner.app
