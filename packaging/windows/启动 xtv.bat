@echo off
chcp 65001 >nul
title xtv
cd /d "%~dp0"

set XTV_SPAWN_ENGINE=1
set XTV_OPEN_BROWSER=1
set XTV_JAVA=%~dp0runtime\bin\java.exe
set XTV_ENGINE_JAR=engine\xtvd.jar
set XTV_ENGINE_LIB=engine\lib\*
set XTV_ENGINE_GUARD=engine\guard\guard-spiders.jar
set XTV_DATA=%~dp0data
set PORT=8080

echo.
echo   xtv 启动中，稍后浏览器会自动打开 http://127.0.0.1:8080
echo   （若没自动打开，手动访问该地址即可）
echo   关闭本窗口 = 退出程序。
echo.

xtvweb.exe
echo.
echo   xtv 已退出。
pause