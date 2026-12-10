#!/bin/bash
# 构建 xtv.app —— 自包含：Swift 前端 + Java 解析引擎 + 内置 JRE + mpv 内核
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 26.0 SDK：SwiftUI 属性 wrapper 非宏版本，兼容纯 CommandLineTools 编译
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
swift build -c release

APP="$ROOT/build/xtv.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/xtv "$APP/Contents/MacOS/xtv"
cp scripts/Info.plist "$APP/Contents/Info.plist"
# 应用图标
if [ -f packaging/icon/AppIcon.icns ]; then
  cp packaging/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
else
  bash scripts/make_icon.sh >/dev/null 2>&1 && cp packaging/icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns" || echo "⚠️ 图标缺失，跳过"
fi

# 1. 解析引擎（含 Guard 预解包）：有 JDK 就重编，没有就用仓库里现成的 xtvd.jar
JDK_BIN="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17}/bin"
if [ -x "$JDK_BIN/javac" ]; then
  ( cd sidecar && mkdir -p out \
      && "$JDK_BIN/javac" -encoding UTF-8 -cp "lib/*" -d out $(find src -name "*.java") \
      && "$JDK_BIN/jar" cf xtvd.jar -C out . )
  echo "✅ sidecar/xtvd.jar 已按源码重新编译"
else
  echo "⚠️ 未找到 javac（${JDK_BIN}），沿用仓库里的 sidecar/xtvd.jar"
fi
mkdir -p "$APP/Contents/Resources/sidecar/lib" "$APP/Contents/Resources/sidecar/guard"
cp sidecar/xtvd.jar "$APP/Contents/Resources/sidecar/"
cp sidecar/lib/*.jar "$APP/Contents/Resources/sidecar/lib/"
cp sidecar/guard/guard-spiders.jar "$APP/Contents/Resources/sidecar/guard/"

# 2. 内置 JRE（jlink 精简，免安装 Java）
if [ ! -x "$ROOT/build/jre/bin/java" ]; then
  echo "缺少 build/jre，正在生成…"
  /opt/homebrew/opt/openjdk@17/bin/jlink \
    --add-modules java.base,java.desktop,java.logging,java.xml,java.naming,java.sql,java.scripting,jdk.crypto.ec,jdk.unsupported,java.management,java.net.http,jdk.jfr,jdk.zipfs,jdk.httpserver \
    --strip-debug --compress=2 --no-header-files --no-man-pages --output "$ROOT/build/jre"
fi
cp -R "$ROOT/build/jre" "$APP/Contents/Resources/jre"

# 3. 内置 mpv 内核（MKV / AVI / RMVB / 全格式兜底）
if [ ! -x "$ROOT/build/mpv/bin/mpv" ] && [ -f "$ROOT/scripts/prepare_mpv.sh" ]; then
  echo "缺少 build/mpv，自动运行 scripts/prepare_mpv.sh …"
  bash "$ROOT/scripts/prepare_mpv.sh" || echo "⚠️ prepare_mpv.sh 失败"
fi
if [ -x "$ROOT/build/mpv/bin/mpv" ]; then
  mkdir -p "$APP/Contents/Resources/bin" "$APP/Contents/Resources/lib"
  cp "$ROOT/build/mpv/bin/mpv" "$APP/Contents/Resources/bin/mpv"
  cp "$ROOT"/build/mpv/lib/*.dylib "$APP/Contents/Resources/lib/"
else
  # 不再直接失败：没有 mpv 只是少了 MKV/AVI 兜底，系统播放器仍可用
  echo "⚠️ 未找到内置 mpv，App 照常构建，但 MKV/AVI/RMVB 只能用系统播放器兜底"
fi

# 3c. libmpv：进程内渲染内核（画面直接画进自家窗口，弹幕/面板才能真内嵌）
LIBMPV_SRC=""
for p in /opt/homebrew/opt/mpv/lib/libmpv.2.dylib /usr/local/opt/mpv/lib/libmpv.2.dylib; do
  if [ -f "$p" ]; then LIBMPV_SRC="$p"; break; fi
done
if [ -n "$LIBMPV_SRC" ]; then
  mkdir -p "$APP/Contents/Resources/lib"
  cp "$LIBMPV_SRC" "$APP/Contents/Resources/lib/libmpv.2.dylib"
  # 包内 dylib 互相引用改成本目录，别人机器上也能跑
  for f in "$APP/Contents/Resources/lib/"*.dylib; do
    otool -L "$f" 2>/dev/null | tail -n +2 | awk '{print $1}' | while read -r dep; do
      base="$(basename "$dep")"
      if [ -f "$APP/Contents/Resources/lib/$base" ]; then
        install_name_tool -change "$dep" "@loader_path/$base" "$f" 2>/dev/null || true
      fi
    done
  done
  install_name_tool -id "@rpath/libmpv.2.dylib" "$APP/Contents/Resources/lib/libmpv.2.dylib" 2>/dev/null || true
  OLDLIB="$(otool -L "$APP/Contents/MacOS/xtv" | awk '/libmpv/{print $1; exit}')"
  if [ -n "$OLDLIB" ]; then
    install_name_tool -change "$OLDLIB" "@executable_path/../Resources/lib/libmpv.2.dylib" "$APP/Contents/MacOS/xtv" || true
  fi
  echo "✅ libmpv 已打入包内（来源 $LIBMPV_SRC）"
else
  echo "⚠️ 未找到 libmpv.2.dylib：进程内播放不可用，将退回外部 mpv 进程"
fi

# 3b. AetherEngine 内核（双层杜比视界 / Atmos）的动态框架与资源
mkdir -p "$APP/Contents/Frameworks"
for fw in .build/release/AetherLib*.framework; do
  [ -d "$fw" ] && cp -R "$fw" "$APP/Contents/Frameworks/"
done
for b in .build/release/AetherEngine_*.bundle; do
  [ -d "$b" ] && cp -R "$b" "$APP/Contents/Resources/"
done
# 可执行文件按 @rpath 找 ../Frameworks 里的 AetherLib*
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/xtv" 2>/dev/null || true

# 4. 签名
# 复制进来的 framework / dylib 是只读的（-r-xr-xr-x），codesign 改不了签名；
# 而且 libmpv 刚被 install_name_tool 改过 install name，原签名必然失效。
# 只读 + 失效签名在 arm64 上会被内核直接 SIGKILL（Code Signature Invalid），
# 所以必须 chmod 后逐个重签，最后再签整包（--deep 在嵌套 framework 上会失败）。
chmod -R u+w "$APP" 2>/dev/null || true
if [ -d "$APP/Contents/Frameworks" ]; then
  for fw in "$APP/Contents/Frameworks/"*.framework; do
    [ -d "$fw" ] && codesign --force -s - "$fw" 2>/dev/null || true
  done
fi
if [ -d "$APP/Contents/Resources/lib" ]; then
  for dy in "$APP/Contents/Resources/lib/"*.dylib; do
    [ -f "$dy" ] && codesign --force -s - "$dy" 2>/dev/null || true
  done
fi
codesign --force -s - "$APP" 2>/dev/null || true
codesign --verify "$APP" 2>/dev/null && echo "✅ 签名校验通过" || echo "⚠️ 签名校验未通过（可能打不开）"

# 5. 打包：DMG（分发主用）+ zip（备用）
VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || echo 0.0.1)"
cd "$ROOT/build"
rm -rf dmg-stage xtv-mac-*.dmg xtv-mac-*.zip
mkdir -p dmg-stage
cp -R xtv.app "dmg-stage/xtv-mac.app"
ln -s /Applications dmg-stage/Applications
# 必须重签：改名后包内路径变了，旧签名会让 arm64 直接 SIGKILL
codesign --force -s - "dmg-stage/xtv-mac.app" 2>/dev/null || true
hdiutil create -volname "xtv-mac" -srcfolder dmg-stage -ov -format UDZO \
  "xtv-mac-$VER.dmg" >/dev/null
rm -rf dmg-stage

echo "✅ app: $APP"
echo "✅ dmg: $ROOT/build/xtv-mac-$VER.dmg  ($(du -sh "$ROOT/build/xtv-mac-$VER.dmg" | cut -f1))"
