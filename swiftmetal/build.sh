#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
xcodebuild -quiet -project "$project_dir/Structura.xcodeproj" -scheme Structura -destination "platform=macOS,arch=arm64" -configuration Release -derivedDataPath "$project_dir/build" CODE_SIGNING_ALLOWED=NO build
