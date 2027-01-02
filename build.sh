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
KEY=
if [[ $1 == release || ( -z $1 && -n $SPARKLE_PUBLIC_KEY ) ]]; then
  ./Tools/sparkle.sh
  if [[ $1 == release ]]; then
    KEY=$(build/sparkle/bin/generate_keys --account com.khizar.cloche -p)
  else
    KEY=$SPARKLE_PUBLIC_KEY
  fi
  [[ ${#KEY} == 44 && $(echo "$KEY" | base64 -D | wc -c) -eq 32 ]] || { echo "Invalid Sparkle public key"; exit 1 }
  FLAGS+=(-D SPARKLE -F build/sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi
xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 $FLAGS Sources/*.swift -o $OUT/Contents/MacOS/Cloche
cp Resources/Info.plist $OUT/Contents/Info.plist
[[ -f Resources/Cloche.icns ]] && cp Resources/Cloche.icns $OUT/Contents/Resources/
for lproj in Resources/*.lproj(N); do cp -R "$lproj" $OUT/Contents/Resources/; done
[[ $1 == demo ]] && plutil -replace CFBundleIdentifier -string com.khizar.cloche.demo $OUT/Contents/Info.plist
# A steady signature keeps the permissions you granted across rebuilds.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
SIGN=(--force --options runtime --sign "${ID:--}")
[[ $1 == release ]] && SIGN=(--force --options runtime --timestamp --sign "${SIGN_ID:?Missing Developer ID}")
if [[ -n $KEY ]]; then
  plutil -insert SUPublicEDKey -string "$KEY" $OUT/Contents/Info.plist
  cp build/sparkle/LICENSE $OUT/Contents/Resources/Sparkle-LICENSE.txt
  FW=$OUT/Contents/Frameworks/Sparkle.framework
  ditto --arch arm64 build/sparkle/Sparkle.framework $FW
  # Cloche isn't sandboxed. Only the two installer helpers are needed.
  rm -rf $FW/{,Versions/Current/}{XPCServices,Headers,PrivateHeaders,Modules}
  codesign $SIGN $FW/Versions/Current/Autoupdate
  codesign $SIGN $FW/Versions/Current/Updater.app
  codesign $SIGN $FW
  # Ad-hoc signatures have no team ID for library validation. Local testing only.
  [[ $1 != release && -z $ID ]] && SIGN=(--force --sign -)
fi
codesign $SIGN $OUT
codesign --verify --deep --strict $OUT
echo "built $OUT"
