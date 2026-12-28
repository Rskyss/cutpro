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
RELEASE_SIGN_MODE=0
RELEASE_SIGN_IDENTITY="${CUTPRO_SIGN_IDENTITY:-CutPro Release Signing}"
RELEASE_CERT_SHA1=""

for arg in "$@"; do
  case "$arg" in
    --universal)
      UNIVERSAL_MODE=1
      ;;
    --release-sign)
      RELEASE_SIGN_MODE=1
      ;;
    *)
      echo "未知参数: $arg（支持: --universal, --release-sign）"
      exit 1
      ;;
  esac
done

if [[ "$RELEASE_SIGN_MODE" -eq 1 ]]; then
  RELEASE_CERT_SHA1="$(
    security find-certificate -c "$RELEASE_SIGN_IDENTITY" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null \
      | awk '/SHA-1 hash:/ {print $3; exit}' || true
  )"
  if [[ -z "$RELEASE_CERT_SHA1" ]]; then
    echo "错误：未在登录钥匙串中找到公开版固定签名证书「$RELEASE_SIGN_IDENTITY」，已中止打包（禁止降级为临时签名）。"
    exit 1
  fi
  echo "已锁定公开版固定签名证书: $RELEASE_SIGN_IDENTITY ($RELEASE_CERT_SHA1)"
fi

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

# 写入标准 Info.plist（声明支持英文与简体中文双语）
cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>zh-Hans</string>
  </array>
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
  <string>0.4</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>CutPro needs Screen Recording access to capture crisp screenshots, scrolling pages, window bounds, screen recordings, and system audio.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>CutPro needs Microphone access when you enable microphone voiceover during screen recording.</string>
</dict>
</plist>
EOF

# 写入系统级双语 InfoPlist.strings（让新安装用户的权限弹窗随系统语言自动显示英文或简体中文）
mkdir -p "$RESOURCES_DIR/en.lproj" "$RESOURCES_DIR/zh-Hans.lproj"
cat > "$RESOURCES_DIR/en.lproj/InfoPlist.strings" << 'EOF'
"CFBundleDisplayName" = "CutPro";
"NSScreenCaptureUsageDescription" = "CutPro needs Screen Recording access to capture crisp screenshots, scrolling pages, window bounds, screen recordings, and system audio.";
"NSMicrophoneUsageDescription" = "CutPro needs Microphone access when you enable microphone voiceover during screen recording.";
EOF
cat > "$RESOURCES_DIR/zh-Hans.lproj/InfoPlist.strings" << 'EOF'
"CFBundleDisplayName" = "CutPro";
"NSScreenCaptureUsageDescription" = "CutPro 需要屏幕录制权限以捕捉高清截图、窗口边界、区域录屏与电脑内部声音。";
"NSMicrophoneUsageDescription" = "开启录屏麦克风开关时，CutPro 需要麦克风权限以录制你的讲解声音。";
EOF

# 可选：若本机存在 .env.local（已被 .gitignore 忽略），仅在非公开签名模式下注入默认 AI 配置
ENV_LOCAL_FILE="$ROOT_DIR/.env.local"
if [[ "$RELEASE_SIGN_MODE" -eq 1 ]]; then
  echo "公开签名模式：已跳过本机 .env.local 私有密钥注入"
elif [[ -f "$ENV_LOCAL_FILE" ]]; then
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

if [[ "$RELEASE_SIGN_MODE" -eq 1 ]]; then
  echo "使用公开版固定证书签名: $RELEASE_SIGN_IDENTITY"
  codesign --force --deep --sign "$RELEASE_CERT_SHA1" "$APP_BUNDLE"
  codesign --verify --deep --strict "$APP_BUNDLE"
  echo "Designated Requirement:"
  codesign -d -r- "$APP_BUNDLE" 2>&1

  # 公开包自动安全审计：确保无私有密钥、无个人邮箱、无公司名
  if /usr/libexec/PlistBuddy -c "Print :CutProAIAPIKey" "$CONTENTS_DIR/Info.plist" >/dev/null 2>&1; then
    echo "安全审计失败：公开包 Info.plist 含 CutProAIAPIKey！"
    exit 1
  fi
  SIGN_DETAILS="$(codesign -dv --verbose=4 "$APP_BUNDLE" 2>&1)"
  if echo "$SIGN_DETAILS" | grep -Eqi '@|Developer ID|Apple Development'; then
    echo "安全审计失败：签名信息中检测到邮箱或非公开自建证书标识！"
    echo "$SIGN_DETAILS"
    exit 1
  fi
  if ! echo "$SIGN_DETAILS" | grep -q "Authority=$RELEASE_SIGN_IDENTITY"; then
    echo "安全审计失败：签名 Authority 与公开版固定证书「$RELEASE_SIGN_IDENTITY」不一致！"
    exit 1
  fi
  echo "安全审计通过：0 私有密钥、0 个人邮箱、0 第三方证书信息"
else
  # 本地开发模式：优先使用本机固定 Apple Development 证书签名（避免每次更新代码后系统重置隐私权限）
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep 'Apple Development' | head -n 1 | awk -F '"' '{print $2}' || true)"
  if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "使用固定开发证书签名: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
  else
    echo "未检测到 Apple Development 证书，使用本地临时签名"
    codesign --force --deep --sign - "$APP_BUNDLE"
  fi
fi

echo "打包完成: $APP_BUNDLE"
