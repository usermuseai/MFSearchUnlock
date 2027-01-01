#!/bin/bash
set -e
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
mkdir -p dist
clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 \
  -dynamiclib -fobjc-arc -O2 -Wall \
  -framework UIKit -framework Foundation \
  -install_name @rpath/MFSearchUnlock-v4.dylib \
  -o dist/MFSearchUnlock-v4.dylib MFSearchUnlock.m
codesign -f -s - dist/MFSearchUnlock-v4.dylib || true
ls -l dist/MFSearchUnlock-v4.dylib
shasum -a 256 dist/MFSearchUnlock-v4.dylib
file dist/MFSearchUnlock-v4.dylib
