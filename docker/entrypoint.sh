#!/bin/sh
# xtv web 入口：先起 Java 解析引擎（xtvd），再起网页服务；一个容器两个进程，tini 负责回收
set -eu

PORT="${PORT:-8080}"
XTVD_BASE="${XTVD_BASE:-http://127.0.0.1:8765}"

echo "[xtv] 启动解析引擎 xtvd …"
java ${JAVA_OPTS:--Xms128m -Xmx768m} \
  -Dxtvd.guard.jar=/app/guard/guard-spiders.jar \
  -cp "/app/xtvd.jar:/app/lib/*" xtvd.Main 8765 &
JAVA_PID=$!

# 等引擎就绪（最多 40 秒），失败也继续起网页，页面会显示引擎不可用
i=0
while [ $i -lt 40 ]; do
  if curl -fsS "$XTVD_BASE/health" >/dev/null 2>&1; then
    echo "[xtv] 解析引擎就绪"
    break
  fi
  if ! kill -0 "$JAVA_PID" 2>/dev/null; then
    echo "[xtv] 解析引擎退出，检查 lib/guard 是否完整"
    break
  fi
  i=$((i + 1))
  sleep 1
done

echo "[xtv] 网页服务启动：http://0.0.0.0:${PORT}"
# 引擎挂了也要让容器继续服务静态页，所以不用 exec 覆盖
/app/xtvweb &
WEB_PID=$!

term() {
  kill "$WEB_PID" 2>/dev/null || true
  kill "$JAVA_PID" 2>/dev/null || true
  wait "$WEB_PID" 2>/dev/null || true
  wait "$JAVA_PID" 2>/dev/null || true
}
trap term INT TERM

while true; do
  if ! kill -0 "$WEB_PID" 2>/dev/null; then
    echo "[xtv] 网页服务退出，整体收尾"
    term
    exit 1
  fi
  sleep 2
done