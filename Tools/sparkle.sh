#!/bin/zsh
# Cache the archive, but only use tools and framework from a verified copy.
set -e
cd "${0:A:h:h}"
VERSION=2.11.2
SHA=5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528
FILE=Sparkle-$VERSION.tar.xz
mkdir -p build
if [[ ! -f build/$FILE ]]; then
  curl -fLsS --proto '=https' --retry 2 "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/$FILE" -o build/$FILE.part
  mv build/$FILE.part build/$FILE
fi
echo "$SHA  build/$FILE" | shasum -a 256 -c - || { rm -f build/$FILE; exit 1 }
rm -rf build/sparkle
mkdir build/sparkle
tar -xJf build/$FILE -C build/sparkle ./Sparkle.framework ./bin ./LICENSE
