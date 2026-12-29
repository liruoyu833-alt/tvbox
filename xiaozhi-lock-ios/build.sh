#!/bin/bash
set +e
xcodebuild -project xiaozhi-lock-ios/XiaozhiLock.xcodeproj -target XiaozhiLock -configuration Release -sdk iphoneos SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO build > build.log 2>&1
code=$?
tail -n 200 build.log
if [ $code -ne 0 ]; then
  grep -E "error:" build.log | head -n 20 | while IFS= read -r line; do
    echo "::error::${line}"
  done
  exit $code
fi
mkdir -p build/Build/Products/Release-iphoneos
cp -r build/Release-iphoneos/XiaozhiLock.app build/Build/Products/Release-iphoneos/
