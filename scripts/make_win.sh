#!/bin/bash
# 产出 Windows 免安装包：build/xtv-win-<ver>.zip
# 依赖：go、jlink（本机 /opt/homebrew/opt/openjdk@17）、curl、python3
set -e
cd "$(dirname "$0")/.."
VER=${1:-0.0.4}
WORK=build/win-work
JLINK=/opt/homebrew/opt/openjdk@17/bin/jlink
mkdir -p "$WORK" build

# 1) Go 服务端交叉编译
( cd server && GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath \
    -ldflags "-s -w" -o "../$WORK/xtvweb.exe" . )

# 2) 精简 Windows 运行时：用 Windows JDK 的 jmods 在本机 jlink 出 45M 左右
if [ ! -d "$WORK/runtime/bin" ]; then
  if [ ! -f "$WORK/jdk.zip" ]; then
    curl -L -o "$WORK/jdk.zip" \
      "https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse"
  fi
  rm -rf "$WORK/jdk" "$WORK/runtime"
  unzip -q "$WORK/jdk.zip" "*/jmods/*" -d "$WORK/jdk"
  JDK=$(ls -d "$WORK"/jdk/*/ | head -1)
  "$JLINK" --module-path "${JDK}jmods" \
    --add-modules java.base,java.desktop,java.logging,java.naming,java.xml,java.sql,java.management,jdk.crypto.ec,jdk.zipfs,java.security.jgss \
    --output "$WORK/runtime" --strip-debug --no-header-files --no-man-pages --compress=2
fi

# 3) 组装
rm -rf "$WORK/pkg" && mkdir -p "$WORK/pkg/engine" "$WORK/pkg/data"
cp "$WORK/xtvweb.exe" "$WORK/pkg/"
cp packaging/windows/"启动 xtv.bat" packaging/windows/使用说明.txt "$WORK/pkg/"
cp -R sidecar/xtvd.jar sidecar/lib sidecar/guard "$WORK/pkg/engine/"
cp -R "$WORK/runtime" "$WORK/pkg/runtime"

# 4) 打包（UTF-8 文件名，Windows 资源管理器可正常显示中文）
python3 - "$WORK" "$VER" <<'PY'
import os, sys, zipfile
work, ver = sys.argv[1], sys.argv[2]
out = f"build/xtv-win-{ver}.zip"
z = zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED)
for root, _, files in os.walk(f"{work}/pkg"):
    for f in files:
        p = os.path.join(root, f)
        z.write(p, os.path.relpath(p, f"{work}/pkg"))
z.close()
print("ok", out, round(os.path.getsize(out)/1048576, 1), "M")
PY