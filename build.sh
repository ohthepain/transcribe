#!/bin/zsh
set -eu
cd "${0:A:h}"
dest=Transcribe.app/Contents
mkdir -p .build
mkdir -p "$dest/MacOS"
cp Info.plist "$dest/Info.plist"
clang -O2 -Iinclude Source/voices.c -L"$dest/Frameworks" -lsherpa-onnx-c-api -Wl,-rpath,@executable_path/../Frameworks -o .build/voices
swiftc -module-cache-path .build/modules -swift-version 5 Source/*.swift -o .build/Transcribe
mv .build/voices .build/Transcribe "$dest/MacOS/"
xattr -d com.apple.FinderInfo Transcribe.app 2>/dev/null || true
codesign --force --deep --sign - Transcribe.app
codesign --verify --deep Transcribe.app
