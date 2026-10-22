#!/bin/zsh
cd ./ws
exec xcodebuild -quiet -project Structura.xcodeproj -scheme Structura -destination 'platform=macOS,arch=arm64' -configuration Release -derivedDataPath ./derived -disableAutomaticPackageResolution -skipPackageUpdates CODE_SIGNING_ALLOWED=NO ENABLE_TESTABILITY=YES ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build-for-testing
