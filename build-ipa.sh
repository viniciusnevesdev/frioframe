#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $(uname -s) != Darwin ]] || ! command -v xcodebuild >/dev/null; then echo 'Requer macOS com Xcode e SDK iPhoneOS.' >&2; exit 2; fi
xcodebuild -version
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
rm -rf build/Payload
mkdir -p build/Payload/FrioFrame.app
xcrun --sdk iphoneos clang -fobjc-arc -arch arm64 -miphoneos-version-min=16.0 -isysroot "$SDK" -c CaptureGuard.m -o build/CaptureGuard.o
APP=build/Payload/FrioFrame.app
xcrun --sdk iphoneos swiftc -parse-as-library -O -swift-version 5 -target arm64-apple-ios16.0 -sdk "$SDK" -import-objc-header CaptureGuard.h CapturePrototype.swift ManualModel.swift ShutterGuide.swift PreviewSurface.swift PreviewPolicy.swift RecordingInteraction.swift CameraScreen.swift FrioFrameApp.swift Diagnostics.swift build/CaptureGuard.o -o "$APP/FrioFrame"
cp Info.plist "$APP/Info.plist"
cp AppIcon60@2x.png AppIcon60@3x.png "$APP/"
plutil -lint "$APP/Info.plist"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
(cd build && rm -f FrioFrame.ipa && zip -qr FrioFrame.ipa Payload)
unzip -t build/FrioFrame.ipa
file "$APP/FrioFrame"
shasum -a 256 build/FrioFrame.ipa
