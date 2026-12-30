#!/bin/bash
#
# Builds the universal plugin (Apple silicon + Intel) and packs it:
#   TARGET=isix  ./package.sh  ->  dist/MRHeartReport-IsiX-<version>.zip
#   TARGET=horos ./package.sh  ->  dist/MRHeartReport-Horos-<version>.zip
#
set -euo pipefail
cd "$(dirname "$0")"
TARGET="${TARGET:-isix}"
if [ "$TARGET" = "horos" ]; then BUILD=build-horos; HOSTNAME=Horos; else BUILD=build; HOSTNAME=IsiX; fi
TARGET="$TARGET" ./build.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" $BUILD/MRHeartReport.osirixplugin/Contents/Info.plist)
NAME="MRHeartReport-$HOSTNAME-$VERSION"
STAGE="dist/$NAME"
rm -rf "$STAGE" "dist/$NAME.zip"
mkdir -p "$STAGE"
cp -R $BUILD/MRHeartReport.osirixplugin "$STAGE/"
cp "Distribution/$HOSTNAME/Install MR Heart.command" "$STAGE/"
chmod +x "$STAGE/Install MR Heart.command"
sed "s/@VERSION@/$VERSION/g" "Distribution/$HOSTNAME/README.txt" > "$STAGE/README.txt"
cp LICENSE NOTICE "$STAGE/"
codesign --verify --deep "$STAGE/MRHeartReport.osirixplugin"
echo "==> Architectures: $(lipo -archs "$STAGE/MRHeartReport.osirixplugin/Contents/MacOS/MRHeartReport")"
(cd dist && ditto -c -k --sequesterRsrc --keepParent "$NAME" "$NAME.zip")
echo "==> Package: $(pwd)/dist/$NAME.zip"
