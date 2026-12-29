#!/bin/bash
set -e
xcodebuild -project xiaozhi-dvr-ios/XiaozhiDVR.xcodeproj -target XiaozhiDVR -configuration Release -sdk iphoneos SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload
base64 -D -i xiaozhi-dvr-ios/font.b64 -o build/Release-iphoneos/XiaozhiDVR.app/title.ttf
cp -r build/Release-iphoneos/XiaozhiDVR.app Payload/
zip -qr XiaozhiDVR-unsigned.ipa Payload
mkdir -p build/Build/Products/Release-iphoneos
cp -r build/Release-iphoneos/XiaozhiDVR.app build/Build/Products/Release-iphoneos/
