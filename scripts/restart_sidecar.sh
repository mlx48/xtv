#!/bin/bash
# 重新编译并重启 xtvd 解析引擎
set -e
cd "$(dirname "$0")/../sidecar"
export PATH=/opt/homebrew/opt/openjdk@17/bin:$PATH
PID=$(lsof -ti :8765 2>/dev/null || true)
[ -n "$PID" ] && kill -9 $PID 2>/dev/null || true
sleep 0.5
mkdir -p out
javac -encoding UTF-8 -cp "lib/*" -d out $(find src -name "*.java")
jar cf xtvd.jar -C out .
nohup java -Xverify:none -cp "xtvd.jar:lib/*" xtvd.Main 8765 > /tmp/xtvd.log 2>&1 &
sleep 1.5
curl -s http://127.0.0.1:8765/health && echo