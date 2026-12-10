package main

import (
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

//go:embed web
var webFS embed.FS

var (
	xtvdBase  = env("XTVD_BASE", "http://127.0.0.1:8765")
	proxyBase = env("XTVD_PROXY", "http://127.0.0.1:9978")
	dataDir   = env("XTV_DATA", "/data")
	statePath = filepath.Join(dataDir, "config.json")
	stateMu   sync.RWMutex
	theState  = &State{Configs: map[string]*TVConfig{}}
)

type State struct {
	Sources     []string             `json:"sources"`
	DanmakuBase string               `json:"danmakuBase"`
	Configs     map[string]*TVConfig `json:"-"`
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func main() {
	// 桌面免安装包：切到 exe 所在目录、数据放同目录 data/、拉起解析引擎
	if os.Getenv("XTV_SPAWN_ENGINE") == "1" {
		dir := appDir()
		_ = os.Chdir(dir)
		if os.Getenv("XTV_DATA") == "" {
			dataDir = filepath.Join(dir, "data")
			statePath = filepath.Join(dataDir, "config.json")
		}
	}
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		log.Printf("数据目录不可写：%v", err)
	}
	loadState()
	spawnEngine()

	mux := http.NewServeMux()
	mux.HandleFunc("/api/state", apiState)
	mux.HandleFunc("/api/sources", apiSources)
	mux.HandleFunc("/api/home", apiHome)
	mux.HandleFunc("/api/list", apiList)
	mux.HandleFunc("/api/detail", apiDetail)
	mux.HandleFunc("/api/play", apiPlay)
	mux.HandleFunc("/api/danmaku", apiDanmaku)
	mux.HandleFunc("/api/danmaku-base", apiDanmakuBase)
	mux.HandleFunc("/proxy", handleProxy)
	mux.HandleFunc("/img", handleImg)
	sub, _ := fs.Sub(webFS, "web")
	mux.Handle("/", http.FileServer(http.FS(sub)))

	addr := ":" + env("PORT", "8080")
	log.Printf("xtv web 已启动 http://0.0.0.0%s", addr)
	go warmConfigs()
	go openBrowser("http://127.0.0.1:" + env("PORT", "8080"))
	log.Fatal(http.ListenAndServe(addr, withLog(mux)))
}

func withLog(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api") || r.URL.Path == "/" {
			log.Printf("%s %s", r.Method, r.URL.String())
		}
		h.ServeHTTP(w, r)
	})
}

// ---------- 状态 ----------

func loadState() {
	b, err := os.ReadFile(statePath)
	if err != nil {
		return
	}
	var s State
	if json.Unmarshal(b, &s) == nil {
		theState.Sources = s.Sources
		theState.DanmakuBase = s.DanmakuBase
	}
}

func saveState() {
	stateMu.RLock()
	out, _ := json.MarshalIndent(State{Sources: theState.Sources, DanmakuBase: theState.DanmakuBase}, "", "  ")
	stateMu.RUnlock()
	_ = os.WriteFile(statePath, out, 0o644)
}

func warmConfigs() {
	stateMu.RLock()
	list := append([]string{}, theState.Sources...)
	stateMu.RUnlock()
	for _, u := range list {
		if err := addSource(u); err != nil {
			log.Printf("源加载失败 %s：%v", u, err)
		} else {
			log.Printf("源已加载 %s", u)
		}
	}
}

func addSource(raw string) error {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return errors.New("地址为空")
	}
	var b []byte
	var err error
	if strings.HasPrefix(raw, "http") {
		b, err = fetchBytes(raw)
	} else {
		b, err = os.ReadFile(raw)
	}
	if err != nil {
		return fmt.Errorf("拉取失败：%v", err)
	}
	cfg, err := parseConfig(b, raw)
	if err != nil {
		return err
	}
	stateMu.Lock()
	theState.Configs[raw] = cfg
	found := false
	for _, s := range theState.Sources {
		if s == raw {
			found = true
		}
	}
	if !found {
		theState.Sources = append(theState.Sources, raw)
	}
	stateMu.Unlock()
	saveState()
	return nil
}

func sitesOf() []map[string]any {
	stateMu.RLock()
	defer stateMu.RUnlock()
	var out []map[string]any
	for _, src := range theState.Sources {
		cfg := theState.Configs[src]
		if cfg == nil {
			out = append(out, map[string]any{"source": src, "error": "未加载"})
			continue
		}
		for _, s := range cfg.Sites {
			out = append(out, map[string]any{
				"key": s.Key, "name": s.Name, "source": src,
				"searchable": s.Searchable, "spider": s.IsSpider(),
			})
		}
	}
	return out
}

func findSite(key string) (*TVConfig, Site, error) {
	stateMu.RLock()
	defer stateMu.RUnlock()
	for _, src := range theState.Sources {
		cfg := theState.Configs[src]
		if cfg == nil {
			continue
		}
		for _, s := range cfg.Sites {
			if s.Key == key {
				return cfg, s, nil
			}
		}
	}
	return nil, Site{}, errors.New("站点不存在或源未加载")
}

// ---------- API ----------

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, err error) {
	writeJSON(w, code, map[string]any{"ok": false, "error": err.Error()})
}

func apiState(w http.ResponseWriter, r *http.Request) {
	stateMu.RLock()
	sources := append([]string{}, theState.Sources...)
	dm := theState.DanmakuBase
	stateMu.RUnlock()
	writeJSON(w, 200, map[string]any{
		"ok": true, "sources": sources, "sites": sitesOf(), "danmakuBase": dm,
	})
}

func apiSources(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case "POST":
		var body struct {
			URL string `json:"url"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if err := addSource(body.URL); err != nil {
			writeErr(w, 400, err)
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "sites": sitesOf()})
	case "DELETE":
		u := r.URL.Query().Get("url")
		stateMu.Lock()
		delete(theState.Configs, u)
		var keep []string
		for _, s := range theState.Sources {
			if s != u {
				keep = append(keep, s)
			}
		}
		theState.Sources = keep
		stateMu.Unlock()
		saveState()
		writeJSON(w, 200, map[string]any{"ok": true, "sites": sitesOf()})
	default:
		writeErr(w, 405, errors.New("不支持的方法"))
	}
}

func apiHome(w http.ResponseWriter, r *http.Request) {
	cfg, site, err := findSite(r.URL.Query().Get("site"))
	if err != nil {
		writeErr(w, 404, err)
		return
	}
	res, err := cfg.home(site)
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "data": res})
}

func apiList(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	cfg, site, err := findSite(q.Get("site"))
	if err != nil {
		writeErr(w, 404, err)
		return
	}
	if wd := strings.TrimSpace(q.Get("wd")); wd != "" {
		list, err := cfg.search(site, wd)
		if err != nil {
			writeErr(w, 502, err)
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "list": list, "page": 1, "pageCount": 1})
		return
	}
	page := 1
	fmt.Sscanf(q.Get("page"), "%d", &page)
	if page < 1 {
		page = 1
	}
	res, err := cfg.category(site, q.Get("cat"), page)
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "data": res})
}

func apiDetail(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	cfg, site, err := findSite(q.Get("site"))
	if err != nil {
		writeErr(w, 404, err)
		return
	}
	v, err := cfg.detail(site, q.Get("id"))
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "data": v})
}

// apiPlay 解析出可直接播放的地址，并统一包一层本站代理（补 Referer、去广告、重写 m3u8）
func apiPlay(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	cfg, site, err := findSite(q.Get("site"))
	if err != nil {
		writeErr(w, 404, err)
		return
	}
	raw := q.Get("url")
	flag := q.Get("flag")
	playURL, needParse, err := cfg.playerURL(site, flag, raw)
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	if needParse {
		resolved, err := cfg.resolveParse(playURL)
		if err != nil {
			writeErr(w, 502, fmt.Errorf("这条线路要解析：%v", err))
			return
		}
		playURL = resolved
	}
	out := "/proxy?url=" + url.QueryEscape(playURL)
	if !strings.HasPrefix(playURL, "http") {
		out = playURL
	}
	writeJSON(w, 200, map[string]any{"ok": true, "url": out, "raw": playURL})
}

func apiDanmakuBase(w http.ResponseWriter, r *http.Request) {
	if r.Method == "POST" {
		var body struct {
			Base string `json:"base"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		stateMu.Lock()
		theState.DanmakuBase = strings.TrimSpace(body.Base)
		stateMu.Unlock()
		saveState()
	}
	stateMu.RLock()
	defer stateMu.RUnlock()
	writeJSON(w, 200, map[string]any{"ok": true, "base": theState.DanmakuBase})
}

func handleImg(w http.ResponseWriter, r *http.Request) {
	raw := r.URL.Query().Get("u")
	target, headers := splitHeaders(raw)
	if target == "" {
		http.Error(w, "missing u", 400)
		return
	}
	req, err := http.NewRequest("GET", target, nil)
	if err != nil {
		http.Error(w, err.Error(), 400)
		return
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/120 Safari/537.36")
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := httpClient.Do(req)
	if err != nil {
		http.Error(w, err.Error(), 502)
		return
	}
	defer resp.Body.Close()
	for _, k := range []string{"Content-Type", "Content-Length", "Cache-Control"} {
		if v := resp.Header.Get(k); v != "" {
			w.Header().Set(k, v)
		}
	}
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}

// ---------- 播放代理 ----------

func handleProxy(w http.ResponseWriter, r *http.Request) {
	target := proxyBase + "/proxy?" + r.URL.RawQuery
	req, err := http.NewRequest("GET", target, nil)
	if err != nil {
		http.Error(w, err.Error(), 400)
		return
	}
	if rg := r.Header.Get("Range"); rg != "" {
		req.Header.Set("Range", rg)
	}
	client := &http.Client{Timeout: 0}
	resp, err := client.Do(req)
	if err != nil {
		http.Error(w, err.Error(), 502)
		return
	}
	defer resp.Body.Close()

	ct := resp.Header.Get("Content-Type")
	isM3U8 := strings.Contains(strings.ToLower(ct), "mpegurl") ||
		strings.Contains(strings.ToLower(r.URL.Query().Get("url")), ".m3u8")

	w.Header().Set("Access-Control-Allow-Origin", "*")
	if isM3U8 && resp.StatusCode < 400 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
		// 引擎把分片地址写成 127.0.0.1:9978，换成同源相对地址，浏览器才够得着
		text := strings.ReplaceAll(string(body), proxyBase, "")
		text = strings.ReplaceAll(text, "http://127.0.0.1:9978", "")
		w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
		w.WriteHeader(200)
		_, _ = w.Write([]byte(text))
		return
	}
	for _, k := range []string{"Content-Type", "Content-Length", "Accept-Ranges", "Content-Range", "Content-Disposition"} {
		if v := resp.Header.Get(k); v != "" {
			w.Header().Set(k, v)
		}
	}
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}

// ---------- 弹幕 ----------

func apiDanmaku(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	name := strings.TrimSpace(q.Get("name"))
	episode := strings.TrimSpace(q.Get("episode"))
	if name == "" {
		writeErr(w, 400, errors.New("缺少片名"))
		return
	}
	stateMu.RLock()
	base := strings.TrimRight(theState.DanmakuBase, "/")
	stateMu.RUnlock()
	if base == "" {
		writeErr(w, 400, errors.New("还没配弹幕接口（设置里填自己的 danmu_api 地址）"))
		return
	}
	fileName := name
	if episode != "" {
		fileName = name + " " + episode
	}
	eid, err := matchDanmaku(base, fileName, episode)
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	if eid == 0 {
		writeJSON(w, 200, map[string]any{"ok": true, "empty": true, "reason": "弹幕库没匹配到这一集"})
		return
	}
	xml, err := danmakuXML(base, eid)
	if err != nil {
		writeErr(w, 502, err)
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "eid": eid, "xml": xml})
}

func matchDanmaku(base, fileName, episode string) (int, error) {
	body, _ := json.Marshal(map[string]string{"fileName": fileName})
	resp, err := httpClient.Post(base+"/api/v2/match", "application/json", strings.NewReader(string(body)))
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	var out struct {
		IsMatched bool `json:"isMatched"`
		Matches   []struct {
			EpisodeID    int    `json:"episodeId"`
			EpisodeTitle string `json:"episodeTitle"`
		} `json:"matches"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return 0, errors.New("弹幕接口返回结构不认识")
	}
	if !out.IsMatched || len(out.Matches) == 0 {
		return 0, nil
	}
	want := episodeNumber(episode)
	for _, m := range out.Matches {
		if want == 0 || episodeNumber(m.EpisodeTitle) == want {
			return m.EpisodeID, nil
		}
	}
	return 0, nil
}

func danmakuXML(base string, eid int) (string, error) {
	resp, err := httpClient.Get(fmt.Sprintf("%s/api/v2/comment/%d?format=xml", base, eid))
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	return string(b), nil
}

func episodeNumber(s string) int {
	n := 0
	for _, r := range s {
		if r >= '0' && r <= '9' {
			n = n*10 + int(r-'0')
			if n > 9999 {
				return 0
			}
		}
	}
	return n
}
