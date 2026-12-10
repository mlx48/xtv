#!/usr/bin/env bash
# iOS 打包脚本：需要 Xcode.app（不是只有 CommandLineTools）
#   ./build.sh            只编（iphoneos，不签名）
#   ./build.sh ipa        编完打成未签名 ipa（Payload/xtv.app），用 Sideloadly/AltStore 自签安装
set -euo pipefail
cd "$(dirname "$0")"

if ! xcodebuild -version >/dev/null 2>&1; then
  cat <<'EOF'
[xtv] 没有可用的 Xcode。

iOS 应用必须用 Xcode 编译，只有 CommandLineTools 是编不了的。
请在 App Store 安装 Xcode 后重跑本脚本；若没装 xcodegen，先：

  brew install xcodegen

然后：

  xcodegen generate && ./build.sh ipa

生成 ios/build/Payload/xtv.app 与 xtv-0.0.1-unsigned.ipa。
EOF
  exit 1
fi

command -v xcodegen >/dev/null || { echo "[xtv] 缺 xcodegen，先 brew install xcodegen"; exit 1; }
[ -d xtv.xcodeproj ] || xcodegen generate

xcodebuild -project xtv.xcodeproj -scheme xtv -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build

APP="build/Build/Products/Release-iphoneos/xtv.app"
echo "[xtv] 产物：$APP"

if [ "${1:-}" = "ipa" ]; then
  rm -rf build/Payload build/xtv-0.0.1-unsigned.ipa
  mkdir -p build/Payload
  cp -R "$APP" build/Payload/
  (cd build && zip -qr xtv-0.0.1-unsigned.ipa Payload)
  echo "[xtv] 未签名 ipa：ios/build/xtv-0.0.1-unsigned.ipa"
  echo "[xtv] 装到 iPhone：用 Sideloadly / AltStore 重新签名安装（免费账号 7 天有效期）"
fi