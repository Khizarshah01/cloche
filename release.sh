#!/bin/zsh
# ./release.sh notes.txt makes dist/Cloche-<version>.dmg and dist/appcast.xml.
# Once per publisher: ./Tools/sparkle.sh && build/sparkle/bin/generate_keys --account com.khizar.cloche
# Apple's check (notarization) needs your Apple login, saved once under the name "cloche-notary":
#   xcrun notarytool store-credentials cloche-notary --team-id <your team ID>
# Already saved one under another name? NOTARY_PROFILE=<that name> ./release.sh notes.txt
# Without it the disk image is still made, but other Macs will refuse to open the app.
set -e
[[ -f $1 && -s $1 ]] || { echo "Usage: ./release.sh path/to/notes.txt (plain text)"; exit 1 }
NOTES=${1:A}
cd "${0:A:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
PROFILE=${NOTARY_PROFILE:-cloche-notary}
PAGE=$(plutil -extract ClochePage raw Resources/Info.plist)
FEED=$(plutil -extract SUFeedURL raw Resources/Info.plist)
[[ $PAGE == https://github.com/*/releases/latest && $FEED == "$PAGE/download/appcast.xml" ]] || { echo "Check ClochePage and SUFeedURL"; exit 1 }
ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')
[[ -n $ID ]] || { echo "No Developer ID Application certificate found"; exit 1 }
SIGN_ID=$ID ./build.sh release
V=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
APP=build/release/Cloche.app; DMG=dist/Cloche-$V.dmg; ROOM=$(mktemp -d)
trap 'rm -rf "$ROOM"' EXIT
mkdir -p dist; rm -f $DMG dist/appcast.xml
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
  spctl -a -vv -t open --context context:primary-signature $DMG
  # Only sign the final, stapled bytes. Don't mix older releases in dist/ into this feed.
  PREFIX=${PAGE%/latest}/download/v$V/
  mkdir $ROOM/feed
  cp $DMG $ROOM/feed/
  cp "$NOTES" $ROOM/feed/Cloche-$V.txt
  build/sparkle/bin/generate_appcast --account com.khizar.cloche --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "$PREFIX" --link "$PAGE" $ROOM/feed
  XML=$ROOM/feed/appcast.xml
  build/sparkle/bin/sign_update --account com.khizar.cloche --verify $XML
  URL=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' $XML)
  [[ $URL == "$PREFIX${DMG:t}" ]] || { echo "Unexpected update URL: $URL"; exit 1 }
  SIG=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' $XML)
  build/sparkle/bin/sign_update --account com.khizar.cloche --verify $DMG "$SIG"
  mv $XML dist/
  echo "ready to share on GitHub release v$V: $DMG and dist/appcast.xml"
else echo "made $DMG, NOT checked by Apple yet: no saved login called $PROFILE"; fi
