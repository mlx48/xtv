#!/bin/bash
# 把系统里的 mpv 及它依赖的第三方库收进 build/mpv/{bin,lib}，
# 供 make_app.sh 打包进 App（MKV / AVI / RMVB 等全格式兜底）。
# 用法：bash scripts/prepare_mpv.sh   |   MPV_SRC=/path/to/mpv bash scripts/prepare_mpv.sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/build/mpv"

SRC_BIN="${MPV_SRC:-$(command -v mpv || true)}"
if [ -z "$SRC_BIN" ] || [ ! -x "$SRC_BIN" ]; then
  echo "❌ 找不到 mpv。先 brew install mpv，或用 MPV_SRC=/path/to/mpv 指定。"
  exit 1
fi
SRC_BIN="$(cd "$(dirname "$SRC_BIN")" && pwd)/$(basename "$SRC_BIN")"

rm -rf "$DEST"
mkdir -p "$DEST/bin" "$DEST/lib"

cp "$SRC_BIN" "$DEST/bin/mpv"
chmod u+w "$DEST/bin/mpv"

# 广度优先收集依赖库（含 @rpath 引用的库，如 brotli）
QUEUE=( "$SRC_BIN" )
SEEN=" "   # macOS 自带 bash 3.2 没有关联数组，用空格串记录已收集的库名

# 把 @rpath/libfoo.dylib 解析成 homebrew 里的真实路径
resolve_lib() {
  local n="$1" d found
  for d in /opt/homebrew/lib /usr/local/lib; do
    [ -f "$d/$n" ] && { echo "$d/$n"; return; }
  done
  found=$(find /opt/homebrew/opt -maxdepth 4 -name "$n" -type f 2>/dev/null | head -1)
  [ -n "$found" ] && echo "$found"
}

while [ ${#QUEUE[@]} -gt 0 ]; do
  CUR="${QUEUE[0]}"
  QUEUE=("${QUEUE[@]:1}")
  while IFS= read -r DEP; do
    [ -z "$DEP" ] && continue
    NAME="$(basename "$DEP")"
    SRC=""
    case "$DEP" in
      /opt/homebrew/*|/usr/local/*) SRC="$DEP" ;;
      @rpath/*) SRC="$(resolve_lib "$NAME")" ;;
      *) continue ;;
    esac
    case "$SEEN" in *" $NAME "*) continue ;; esac
    SEEN="$SEEN$NAME "
    if [ -z "$SRC" ] || [ ! -f "$SRC" ]; then
      echo "⚠️ 依赖找不到，跳过：$DEP"
      continue
    fi
    cp "$SRC" "$DEST/lib/$NAME"
    chmod u+w "$DEST/lib/$NAME"
    QUEUE+=( "$DEST/lib/$NAME" )
  done < <(otool -L "$CUR" 2>/dev/null | tail -n +2 | awk '{print $1}')
done

# 重写依赖路径：库之间用 @loader_path，主程序用 @executable_path/../lib
for LIB in "$DEST"/lib/*.dylib; do
  [ -f "$LIB" ] || continue
  install_name_tool -id "@loader_path/$(basename "$LIB")" "$LIB" 2>/dev/null || true
  while IFS= read -r DEP; do
    [ -z "$DEP" ] && continue
    case "$DEP" in
      /opt/homebrew/*|/usr/local/*|@rpath/*)
        install_name_tool -change "$DEP" "@loader_path/$(basename "$DEP")" "$LIB" 2>/dev/null || true
        ;;
    esac
  done < <(otool -L "$LIB" 2>/dev/null | tail -n +2 | awk '{print $1}')
done

while IFS= read -r DEP; do
  [ -z "$DEP" ] && continue
  case "$DEP" in
    /opt/homebrew/*|/usr/local/*|@rpath/*)
      install_name_tool -change "$DEP" "@executable_path/../lib/$(basename "$DEP")" "$DEST/bin/mpv" 2>/dev/null || true
      ;;
  esac
done < <(otool -L "$DEST/bin/mpv" 2>/dev/null | tail -n +2 | awk '{print $1}')

# ad-hoc 签名，否则拷进 .app 后会被 Gatekeeper 拦
codesign --force -s - "$DEST/bin/mpv" 2>/dev/null || true
for LIB in "$DEST"/lib/*.dylib; do
  [ -f "$LIB" ] || continue
  codesign --force -s - "$LIB" 2>/dev/null || true
done

echo "✅ 已准备好内置 mpv：$("$DEST/bin/mpv" --version 2>/dev/null | head -1)"
echo "   库文件 $(ls "$DEST/lib" | wc -l | tr -d ' ') 个，总大小 $(du -sh "$DEST" | cut -f1)"