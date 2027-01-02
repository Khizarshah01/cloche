#!/bin/zsh
setopt extendedglob
# Clicks through both styles in a scripted test copy. Changes nothing on this Mac. Pictures land in build/shots.
# ./test.sh --behind does it behind your other windows, so you can keep working.
cd "${0:A:h}"
mkdir -p build
./build.sh demo >/dev/null 2>build/test-build.log || { grep error: build/test-build.log; exit 1 }
bad=0
# The network counters, through the app's own history of the last two minutes.
DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer} xcrun swiftc -swift-version 5 -target arm64-apple-macos27.0 -Onone -D DEMO -parse-as-library Sources/*.swift~*/main.swift Tests/TrafficMeterTests.swift -o build/traffic 2>build/test-build.log || { grep error: build/test-build.log; exit 1 }
./build/traffic || bad=1
for part in cleanup settings alerts still leave moves panemoves; do
  out=$(mktemp)
  ./build/ClocheDemo.app/Contents/MacOS/Cloche $part $@ "/System/Library/Desktop Pictures/Sonoma.heic" >$out 2>&1 & app=$!
  ( sleep 60; kill -9 $app 2>/dev/null ) & guard=$!
  wait $app; kill $guard 2>/dev/null
  if grep -q PASSED $out; then grep -iE "passed$" $out; else echo "FAILED: $part"; tail -5 $out; bad=1; fi
  rm -f $out
done
exit $bad
