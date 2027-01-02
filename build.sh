#!/bin/zsh
# Builds Cloche.app. Pass "demo" for the scripted test build.
set -e
cd "${0:A:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
OUT=build/Cloche.app; FLAGS=(-O)
[[ $1 == demo ]] && { OUT=build/ClocheDemo.app; FLAGS=(-Onone -D DEMO) }
[[ $1 == verify ]] && { OUT=build/ClocheVerify.app; FLAGS=(-O -D VERIFY) }
[[ $1 == release ]] && OUT=build/release/Cloche.app
rm -rf $OUT; mkdir -p $OUT/Contents/MacOS $OUT/Contents/Resources
xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 $FLAGS Sources/*.swift -o $OUT/Contents/MacOS/Cloche
cp Resources/Info.plist $OUT/Contents/Info.plist
[[ -f Resources/Cloche.icns ]] && cp Resources/Cloche.icns $OUT/Contents/Resources/
for lproj in Resources/*.lproj(N); do cp -R "$lproj" $OUT/Contents/Resources/; done
[[ $1 == demo ]] && plutil -replace CFBundleIdentifier -string com.khizar.cloche.demo $OUT/Contents/Info.plist
# A steady signature keeps the permissions you granted across rebuilds.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
if [[ $1 == release ]]; then codesign --force --options runtime --timestamp --sign "$SIGN_ID" $OUT; else codesign --force --options runtime --sign "${ID:--}" $OUT; fi
echo "built $OUT"
