package main

import (
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"time"
)

// 桌面版（Windows / macOS 免安装包）用：进程内拉起 Java 解析引擎，再自动开浏览器。
// 容器版不设置这些环境变量，行为完全不变。

func spawnEngine() {
	if os.Getenv("XTV_SPAWN_ENGINE") != "1" {
		return
	}
	java := env("XTV_JAVA", "java")
	jar := env("XTV_ENGINE_JAR", "engine/xtvd.jar")
	lib := env("XTV_ENGINE_LIB", "engine/lib/*")
	guard := env("XTV_ENGINE_GUARD", "engine/guard/guard-spiders.jar")
	cp := jar + string(os.PathListSeparator) + lib
	args := []string{"-Xms128m", "-Xmx768m", "-Dxtvd.guard.jar=" + guard, "-cp", cp, "xtvd.Main", "8765"}
	cmd := exec.Command(java, args...)
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if err := cmd.Start(); err != nil {
		log.Printf("[xtv] 解析引擎启动失败：%v（网页仍可用，仅解析站点不可用）", err)
		return
	}
	go func() { log.Printf("[xtv] 解析引擎退出：%v", cmd.Wait()) }()

	deadline := time.Now().Add(60 * time.Second)
	for time.Now().Before(deadline) {
		resp, err := http.Get(xtvdBase + "/health")
		if err == nil {
			resp.Body.Close()
			if resp.StatusCode == 200 {
				log.Printf("[xtv] 解析引擎就绪")
				return
			}
		}
		time.Sleep(800 * time.Millisecond)
	}
	log.Printf("[xtv] 等解析引擎超时，继续启动网页")
}

func openBrowser(u string) {
	if os.Getenv("XTV_OPEN_BROWSER") != "1" {
		return
	}
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", u)
	case "darwin":
		cmd = exec.Command("open", u)
	default:
		cmd = exec.Command("xdg-open", u)
	}
	_ = cmd.Start()
}

// 把相对路径转成可执行文件所在目录下的绝对路径，双击启动也不会找错地方
func appDir() string {
	exe, err := os.Executable()
	if err != nil {
		return "."
	}
	return filepath.Dir(exe)
}