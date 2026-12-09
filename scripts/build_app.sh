#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CutPro"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
TMP_ICON_DIR="$ROOT_DIR/.tmp_iconbuild"

UNIVERSAL_MODE=0
for arg in "$@"; do
  if [[ "$arg" == "--universal" ]]; then
    UNIVERSAL_MODE=1
  fi
done

cd "$ROOT_DIR"
if [[ "$UNIVERSAL_MODE" -eq 1 ]]; then
  echo "正在编译 $APP_NAME (Release · Universal: arm64 + x86_64)..."
  swift build -c release --arch arm64 --arch x86_64
  BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
  echo "正在编译 $APP_NAME (Release)..."
  swift build -c release
  BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$BIN_PATH" ]]; then
  echo "未找到编译产物: $BIN_PATH"
  exit 1
fi
echo "产物架构信息: $(lipo -info "$BIN_PATH")"

echo "正在组装 $APP_BUNDLE ..."
rm -rf "$APP_BUNDLE" "$TMP_ICON_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$TMP_ICON_DIR/AppIcon.iconset"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# 使用原生 Swift 生成 1024x1024 极光靛紫剪刀应用图标
cat > "$TMP_ICON_DIR/make_icon.swift" << 'EOF'
import AppKit

let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = NSSize(width: size, height: size)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: 64, y: 64, width: size - 128, height: size - 128)
let bgPath = NSBezierPath(roundedRect: rect, xRadius: 210, yRadius: 210)

let gradient = NSGradient(
    starting: NSColor(srgbRed: 0x81/255, green: 0x8C/255, blue: 0xF8/255, alpha: 1),
    ending: NSColor(srgbRed: 0x4F/255, green: 0x46/255, blue: 0xE5/255, alpha: 1)
)!
gradient.draw(in: bgPath, angle: -45)

NSColor.white.withAlphaComponent(0.24).setStroke()
bgPath.lineWidth = 10
bgPath.stroke()

// 绘制居中纯白剪刀图标
let transform = NSAffineTransform()
transform.translateX(by: 240, yBy: 240)
transform.scale(by: 22.5)
transform.concat()

NSColor.white.setStroke()
let p = NSBezierPath()
p.lineWidth = 2.1
p.lineCapStyle = .round
p.lineJoinStyle = .round
p.appendOval(in: NSRect(x: 3, y: 15, width: 6, height: 6))
p.appendOval(in: NSRect(x: 3, y: 3, width: 6, height: 6))
p.move(to: NSPoint(x: 20, y: 20))
p.line(to: NSPoint(x: 8.12, y: 8.12))
p.move(to: NSPoint(x: 14.47, y: 9.52))
p.line(to: NSPoint(x: 20, y: 4))
p.move(to: NSPoint(x: 8.12, y: 15.88))
p.line(to: NSPoint(x: 12, y: 12))
p.stroke()

NSGraphicsContext.restoreGraphicsState()

let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
EOF

swift "$TMP_ICON_DIR/make_icon.swift" "$TMP_ICON_DIR/icon_1024.png"

for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$TMP_ICON_DIR/icon_1024.png" --out "$TMP_ICON_DIR/AppIcon.iconset/icon_${sz}x${sz}.png" >/dev/null
  double_sz=$((sz * 2))
  sips -z $double_sz $double_sz "$TMP_ICON_DIR/icon_1024.png" --out "$TMP_ICON_DIR/AppIcon.iconset/icon_${sz}x${sz}@2x.png" >/dev/null
done

iconutil -c icns "$TMP_ICON_DIR/AppIcon.iconset" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$TMP_ICON_DIR"

# 写入标准 Info.plist
cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleExecutable</key>
  <string>CutPro</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.cutpro.mac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>CutPro</string>
  <key>CFBundleDisplayName</key>
  <string>CutPro</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.2.2</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>CutPro 需要屏幕录制权限以捕捉桌面高清截图和窗口边界。</string>
</dict>
</plist>
EOF

# 可选：若本机存在 .env.local（已被 .gitignore 忽略），将其中的默认 AI 配置注入当前打包产物
ENV_LOCAL_FILE="$ROOT_DIR/.env.local"
if [[ -f "$ENV_LOCAL_FILE" ]]; then
  echo "检测到本机 .env.local，正在注入默认 AI 配置..."
  inject_plist_string() {
    local key="$1"
    local val="$2"
    if [[ -n "$val" ]]; then
      /usr/libexec/PlistBuddy -c "Delete :$key" "$CONTENTS_DIR/Info.plist" 2>/dev/null || true
      /usr/libexec/PlistBuddy -c "Add :$key string $val" "$CONTENTS_DIR/Info.plist"
    fi
  }
  while IFS='=' read -r raw_key raw_val || [[ -n "$raw_key" ]]; do
    key="${raw_key//[[:space:]]/}"
    [[ -z "$key" || "$key" == \#* ]] && continue
    val="${raw_val%$'\r'}"
    val="${val#\"}"
    val="${val%\"}"
    case "$key" in
      CUTPRO_AI_BASE_URL)        inject_plist_string "CutProAIBaseURL" "$val" ;;
      CUTPRO_AI_API_KEY)         inject_plist_string "CutProAIAPIKey" "$val" ;;
      CUTPRO_AI_TRANSLATE_MODEL) inject_plist_string "CutProAITranslateModel" "$val" ;;
      CUTPRO_AI_VISION_MODEL)    inject_plist_string "CutProAIVisionModel" "$val" ;;
    esac
  done < "$ENV_LOCAL_FILE"
fi

# 优先使用本机固定 Apple Development 证书签名（避免每次更新代码后系统重置隐私权限）
SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Apple Development' | head -n 1 | awk -F '"' '{print $2}' || true)"
if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "使用固定开发证书签名: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  echo "未检测到 Apple Development 证书，使用本地临时签名"
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "打包完成: $APP_BUNDLE"
