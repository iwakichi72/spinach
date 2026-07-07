#!/bin/sh
# spinach.app を dist/ に生成する（Dock・Finderから起動できる形式）
set -e
cd "$(dirname "$0")"

swift build -c release

APP="dist/spinach.app"

clean_app_xattrs() {
    # quarantine や Finder 情報などの拡張属性が残ると codesign 検証で弾かれるため消しておく
    xattr -cr "$APP"
    xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
    xattr -d "com.apple.fileprovider.fpfs#P" "$APP" 2>/dev/null || true
}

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
clean_app_xattrs
codesign --force -s - "$APP"
sleep 1
clean_app_xattrs
codesign --verify "$APP"
sleep 1
clean_app_xattrs

echo "生成完了: $APP"
echo "Dockに常駐させるには: open dist/ で Finder を開き、spinach.app を Dock へドラッグ"
