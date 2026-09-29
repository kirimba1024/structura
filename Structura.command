#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
app="$project_dir/swiftmetal/build/package/Structura.app"
if [ -d "$app" ]; then
    exec open "$app" --args "$@"
fi
exec "$project_dir/swiftmetal/run.sh" "$@"
