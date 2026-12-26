#!/bin/bash
set -e
xcodebuild -project xiaozhi-dvr-ios/XiaozhiDVR.xcodeproj -target XiaozhiDVR -configuration Release -sdk iphoneos SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload
cp -r build/Release-iphoneos/XiaozhiDVR.app Payload/
zip -qr XiaozhiDVR-unsigned.ipa Payload
mkdir -p build/Build/Products/Release-iphoneos
cp -r build/Release-iphoneos/XiaozhiDVR.app build/Build/Products/Release-iphoneos/
