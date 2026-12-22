#!/bin/bash
# Test: a build that gives a warning is never installed.
#
# Runs build.sh against an xcodebuild that succeeds with a warning.

cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
name=$(sed -n 's/^APP_NAME=//p' build.sh)
app="$tmp/app/build/DerivedData/Build/Products/Debug-iphoneos/$name.app"
mkdir -p "$tmp/bin" "$tmp/app/Sources" "$tmp/app/$name.xcodeproj" "$app"
cp "$root/build.sh" "$tmp/app/"
touch "$tmp/app/Config.xcconfig"

printf '#!/bin/bash\necho "tool[1:2] warning: oxygen low"\necho "** BUILD SUCCEEDED **"\n' > "$tmp/bin/xcodebuild"
printf '#!/bin/bash\necho INSTALLED\n' > "$tmp/bin/xcrun"
chmod +x "$tmp/bin/"*

out=$(cd "$tmp/app" && PATH="$tmp/bin:$PATH" ./build.sh 2>&1)
status=$?
if [ "$status" -ne 0 ] && [ ! -d "$app" ] && ! grep -q INSTALLED <<< "$out" \
    && grep -q "^error: the build gave warnings" <<< "$out"; then
    echo "✓ build-warnings: a build with a warning stops before the install"
    exit 0
fi
echo "✗ build-warnings: build.sh let a build with a warning through (exit $status)."
echo "    A warning counts as an error. Restore the warnings.log check in"
echo "    _template/ios-build.sh, then run _template/sync-build-scripts.sh. Output was:"
sed 's/^/      /' <<< "$out"
exit 1
