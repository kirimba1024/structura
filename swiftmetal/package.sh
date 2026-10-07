#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
"$project_dir/build.sh"
package_dir="$project_dir/build/package"
mkdir -p "$package_dir"
ditto "$project_dir/build/Build/Products/Release/Structura.app" "$package_dir/Structura.app"
codesign --force --deep --sign - "$package_dir/Structura.app"
codesign --verify --deep --strict "$package_dir/Structura.app"
ditto -c -k --sequesterRsrc --keepParent "$package_dir/Structura.app" "$package_dir/Structura-macOS-arm64.zip"
symbols_dir="$package_dir/symbols"
mkdir -p "$symbols_dir"
ditto "$project_dir/build/Build/Products/Release/Structura.app.dSYM" "$symbols_dir/Structura.app.dSYM"
dwarfdump --uuid "$package_dir/Structura.app/Contents/MacOS/Structura" > "$symbols_dir/build-uuid.txt"
dwarfdump --uuid "$symbols_dir/Structura.app.dSYM" >> "$symbols_dir/build-uuid.txt"
ditto -c -k --sequesterRsrc --keepParent "$symbols_dir" "$package_dir/Structura-symbols.zip"
