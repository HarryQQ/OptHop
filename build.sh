#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:-$project_dir/.build/OptHop.app}"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
xcrun swiftc -swift-version 6 -O -gnone -target "$(uname -m)-apple-macosx14.0" \
  -framework AppKit -framework Carbon -framework SwiftUI -framework ServiceManagement \
  "$project_dir/Configuration.swift" "$project_dir/HotKeys.swift" "$project_dir/HUD.swift" \
  "$project_dir/LoginItem.swift" "$project_dir/Settings.swift" "$project_dir/main.swift" -o "$app_dir/Contents/MacOS/OptHop"
icons="$project_dir/.build/OptHop.iconset"
xcrun swift "$project_dir/MakeIcon.swift" "$icons"
iconutil -c icns "$icons" -o "$app_dir/Contents/Resources/AppIcon.icns"
cp "$project_dir/config.example.json" "$app_dir/Contents/Resources/config.example.json"

cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>OptHop</string>
  <key>CFBundleIdentifier</key><string>local.opthop.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleName</key><string>OptHop</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST

if LC_ALL=C grep -aEq '/(Users|home)/|/private/var/folders/' "$app_dir/Contents/MacOS/OptHop"; then
  echo "可执行文件包含本机路径，停止签名。" >&2
  exit 1
fi
# SMAppService 需要完整的应用包签名；本地构建使用 ad-hoc 签名，不代表 Developer ID 公证。
codesign --force --sign - "$app_dir"
codesign --verify --strict "$app_dir"

printf '构建完成：%s\n' "$app_dir"
