#!/bin/bash
set -e
xcodebuild -project xiaozhi-dvr-ios/XiaozhiDVR.xcodeproj -target XiaozhiDVR -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
mkdir -p Payload
cp -r build/Build/Products/Release-iphoneos/XiaozhiDVR.app Payload/
zip -qr XiaozhiDVR-unsigned.ipa Payload
