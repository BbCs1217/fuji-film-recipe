#!/bin/sh
# "X-T6 Recipe.app"을 프로젝트 폴더에 만든다. Xcode 없이 Command Line Tools만 있으면 된다.
set -e
cd "$(dirname "$0")"
swift build -c release --product XT6App
APP="X-T6 Recipe.app"
mkdir -p "$APP/Contents/MacOS"
# 실행 중인 앱의 파일을 덮어쓰면 그 앱이 죽으므로 새 파일로 바꿔 넣는다.
rm -f "$APP/Contents/MacOS/XT6App"
cp "$(swift build -c release --show-bin-path)/XT6App" "$APP/Contents/MacOS/XT6App"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.xt6recipe</string>
<key>CFBundleName</key><string>X-T6 Recipe</string>
<key>CFBundleExecutable</key><string>XT6App</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>XT6DataDirectory</key><string>$PWD</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "완성: $PWD/$APP"
