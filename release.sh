#!/bin/zsh
# Makes dist/Cloche-<version>.dmg for other people's Macs.
# Apple's check (notarization) needs your Apple login, saved once under the name "cloche-notary":
#   xcrun notarytool store-credentials cloche-notary --team-id <your team ID>
# Already saved one under another name? NOTARY_PROFILE=<that name> ./release.sh
# Without it the disk image is still made, but other Macs will refuse to open the app.
set -e
cd "${0:A:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
PROFILE=${NOTARY_PROFILE:-cloche-notary}
ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')
[[ -n $ID ]] || { echo "No Developer ID Application certificate found"; exit 1 }
SIGN_ID=$ID ./build.sh release
V=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
APP=build/release/Cloche.app; DMG=dist/Cloche-$V.dmg; ROOM=$(mktemp -d)
mkdir -p dist; rm -f $DMG
ditto $APP $ROOM/Cloche.app; ln -s /Applications $ROOM/Applications
checked=no
if xcrun notarytool history --keychain-profile $PROFILE >/dev/null 2>&1; then
  # The app itself is checked and stapled first, so it also opens without internet.
  ditto -c -k --keepParent $APP $ROOM/Cloche.zip
  xcrun notarytool submit $ROOM/Cloche.zip --keychain-profile $PROFILE --wait
  rm $ROOM/Cloche.zip; xcrun stapler staple $ROOM/Cloche.app; checked=yes
fi
hdiutil create -quiet -volname Cloche -srcfolder $ROOM -format UDZO $DMG
codesign --sign $ID --timestamp $DMG
if [[ $checked == yes ]]; then
  xcrun notarytool submit $DMG --keychain-profile $PROFILE --wait; xcrun stapler staple $DMG
  spctl -a -vv -t open --context context:primary-signature $DMG; echo "ready to share: $DMG"
else echo "made $DMG, NOT checked by Apple yet: no saved login called $PROFILE"; fi
rm -rf $ROOM
