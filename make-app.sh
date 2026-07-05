#!/bin/sh
# spinach.app を dist/ に生成する（Dock・Finderから起動できる形式）
set -e
cd "$(dirname "$0")"

swift build -c release

APP="dist/spinach.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp .build/release/spinach "$APP/Contents/MacOS/spinach"

if [ -f AppIcon.icns ]; then
    cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>spinach</string>
    <key>CFBundleIdentifier</key>
    <string>local.spinach</string>
    <key>CFBundleName</key>
    <string>spinach</string>
    <key>CFBundleDisplayName</key>
    <string>spinach</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
</dict>
</plist>
PLIST

# ad-hoc署名（ローカル実行用）
codesign --force -s - "$APP"

echo "生成完了: $APP"
echo "Dockに常駐させるには: open dist/ で Finder を開き、spinach.app を Dock へドラッグ"
