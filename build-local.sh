#!/bin/bash
# Cross-compile on Linux with self-written minimal headers/stubs (stub/).
# GitHub Actions macOS runs for this account get cancelled instantly,
# and no iOS SDK is available locally, hence this route.
set -e
cd "$(dirname "$0")"
mkdir -p dist bin
ln -sf /usr/local/bin/lld bin/ld64.lld
clang -target arm64-apple-ios15.0 -nostdinc -isystem stub/include \
  -Fstub/frameworks -Lstub/lib -B"$PWD/bin" -fuse-ld=lld \
  -dynamiclib -fobjc-arc -O2 \
  -framework UIKit -framework Foundation -framework CoreFoundation \
  -lobjc -lSystem -Wl,-undefined,dynamic_lookup -Wl,-adhoc_codesign \
  -install_name @rpath/MFSearchUnlock-v4.dylib \
  -o dist/MFSearchUnlock-v4.dylib MFSearchUnlock.m
ls -l dist/MFSearchUnlock-v4.dylib
sha256sum dist/MFSearchUnlock-v4.dylib
