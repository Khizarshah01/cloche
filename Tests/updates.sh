#!/bin/zsh
# An isolated install and relaunch, using a throwaway key and a loopback feed.
set -e
cd "${0:A:h:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
./Tools/sparkle.sh
ROOM=$(mktemp -d)
ID=local.cloche.update-test.$(uuidgen)
SERVER=
cleanup() {
  [[ -z $SERVER ]] || kill $SERVER 2>/dev/null || true
  defaults delete "$ID" 2>/dev/null || true
  rm -rf "$ROOM" "$HOME/Library/Caches/$ID"
}
trap cleanup EXIT
mkdir $ROOM/{feed,build,image}
cp -R Sources Resources Tools build.sh $ROOM/
cp Tests/UpdateTest.swift $ROOM/Sources/main.swift
cp build/Sparkle-*.tar.xz $ROOM/build/
cd $ROOM
python3 -I -c '
import http.server as http, functools, os
class Feed(http.SimpleHTTPRequestHandler):
    def do_GET(self):
        if os.path.exists("retry/offline"):
            self.send_error(503)
            return
        if os.path.exists("retry/current"):
            self.path = "/current.xml"
        super().do_GET()
handler = functools.partial(Feed, directory="feed")
server = http.HTTPServer(("127.0.0.1", 0), handler)
with open("port", "w") as f: print(server.server_port, file=f)
server.serve_forever()' &
SERVER=$!
for i in {1..100}; do [[ -s port ]] && break; sleep 0.1; done
URL=http://127.0.0.1:$(cat port)
plutil -replace CFBundleIdentifier -string "$ID" Resources/Info.plist
plutil -replace CFBundleName -string ClocheUpdateTest Resources/Info.plist
plutil -replace CFBundleDisplayName -string ClocheUpdateTest Resources/Info.plist
plutil -replace SUFeedURL -string "$URL/appcast.xml" Resources/Info.plist
plutil -replace CFBundleVersion -string 1 Resources/Info.plist
plutil -replace CFBundleShortVersionString -string 1.0 Resources/Info.plist
KEY=$(xcrun swift -e 'import CryptoKit; import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: "test.key"))
print(key.publicKey.rawRepresentation.base64EncodedString())')
SPARKLE_PUBLIC_KEY=$KEY ./build.sh
# Use the same ad-hoc identity for both copies even on a developer's Mac.
codesign --force --sign - build/Cloche.app
ditto build/Cloche.app image/Cloche.app
plutil -replace CFBundleVersion -string 2 image/Cloche.app/Contents/Info.plist
plutil -replace CFBundleShortVersionString -string 2.0 image/Cloche.app/Contents/Info.plist
codesign --force --sign - image/Cloche.app
hdiutil create -quiet -volname ClocheUpdateTest -srcfolder image -format UDZO feed/Cloche-2.0.dmg
echo "Test release notes" > feed/Cloche-2.0.txt
# Keep Sparkle's extracted app cache with the throwaway build.
CFFIXED_USER_HOME="$ROOM" build/sparkle/bin/generate_appcast --ed-key-file test.key --embed-release-notes --maximum-deltas 0 --download-url-prefix "$URL/" feed
build/sparkle/bin/sign_update --ed-key-file test.key --verify feed/appcast.xml
# A second, signed feed with only the installed version.
mkdir current
ditto -c -k --keepParent build/Cloche.app current/Cloche-1.0.zip
CFFIXED_USER_HOME="$ROOM" build/sparkle/bin/generate_appcast --ed-key-file test.key --maximum-deltas 0 --download-url-prefix "$URL/" current
cp current/appcast.xml feed/current.xml
for mode in invalid manual staged quit retry; do
  defaults delete "$ID" 2>/dev/null || true
  mkdir "$mode"
  ditto build/Cloche.app "$mode/Cloche.app"
  if [[ $mode == invalid ]]; then
    plutil -remove SUPublicEDKey "$mode/Cloche.app/Contents/Info.plist"
    codesign --force --sign - "$mode/Cloche.app"
  fi
  "$mode/Cloche.app/Contents/MacOS/Cloche" "$mode"
  if [[ $mode == manual || $mode == staged || $mode == quit ]]; then
    # Give an unwanted relaunch the same time to show up as an expected one.
    for i in {1..100}; do [[ -f $mode/relaunched ]] && break; sleep 0.1; done
    [[ $(plutil -extract CFBundleVersion raw "$mode/Cloche.app/Contents/Info.plist") == 2 ]] || { echo "Update was not installed"; exit 1 }
    if [[ $mode == quit ]]; then
      [[ ! -f $mode/relaunched ]] || { echo "Unexpected relaunch after quit"; exit 1 }
    else
      [[ -f $mode/relaunched && $(cat "$mode/relaunched") == ok ]] || { echo "Relaunch or preference check failed"; exit 1 }
    fi
  fi
  codesign --verify --deep --strict "$mode/Cloche.app"
  echo "UPDATE ($mode) PASSED"
done
