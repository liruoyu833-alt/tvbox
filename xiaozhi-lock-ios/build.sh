#!/bin/bash
set -e
xcodebuild -project xiaozhi-lock-ios/XiaozhiLock.xcodeproj -target XiaozhiLock -configuration Release -sdk iphoneos SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build
mkdir -p build/Build/Products/Release-iphoneos
cp -r build/Release-iphoneos/XiaozhiLock.app build/Build/Products/Release-iphoneos/
