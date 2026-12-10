package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// ---------- 数据模型（对齐 TVBox 标准返回） ----------

type Site struct {
	Key         string `json:"key"`
	Name        string `json:"name"`
	Type        int    `json:"type"`
	Api         string `json:"api"`
	Ext         string `json:"ext,omitempty"`
	Jar         string `json:"jar,omitempty"`
	Searchable  bool   `json:"searchable"`
	QuickSearch bool   `json:"quickSearch"`
	Flag        int    `json:"flag"` // 播放地址是否需要解析
}

func (s Site) IsSpider() bool { return strings.HasPrefix(s.Api, "csp_") }

type ParseLine struct {
	Name string `json:"name"`
	Type int    `json:"type"`
	URL  string `json:"url"`
}

type LiveSource struct {
	Name string `json:"name"`
	URL  string `json:"url"`
}

type TVConfig struct {
	Spider    string       `json:"spider"`
	Sites     []Site       `json:"sites"`
	Parses    []ParseLine  `json:"parses"`
	Lives     []LiveSource `json:"lives"`
	Wallpaper string       `json:"wallpaper,omitempty"`
	Source    string       `json:"source"`
}

type Episode struct {
	Name string `json:"name"`
	URL  string `json:"url"`
}

type Vod struct {
	ID       string      `json:"id"`
	Name     string      `json:"name"`
	Pic      string      `json:"pic"`
	Remarks  string      `json:"remarks"`
	TypeName string      `json:"typeName"`
	Content  string      `json:"content,omitempty"`
	Year     string      `json:"year,omitempty"`
	Area     string      `json:"area,omitempty"`
	Actor    string      `json:"actor,omitempty"`
	Director string      `json:"director,omitempty"`
	PlayFrom []string    `json:"playFrom,omitempty"`
	PlayURLs [][]Episode `json:"playUrls,omitempty"`
}

type Category struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type HomeResult struct {
	Class     []Category `json:"class"`
	List      []Vod      `json:"list"`
	Page      int        `json:"page"`
	PageCount int        `json:"pageCount"`
}

// ---------- 配置解析 ----------

var httpClient = &http.Client{Timeout: 25 * time.Second}

func fetchBytes(u string) ([]byte, error) {
	req, err := http.NewRequest("GET", u, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/120 Safari/537.36")
	resp, err := httpClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, 32<<20))
}

// parseConfig 宽容解析：标准 JSON / base64 包装 / 前后有杂字符
func parseConfig(raw []byte, source string) (*TVConfig, error) {
	s := strings.TrimSpace(string(raw))
	s = strings.TrimPrefix(s, "\ufeff")
	if !strings.HasPrefix(s, "{") && !strings.HasPrefix(s, "[") {
		clean := strings.ReplaceAll(strings.ReplaceAll(s, "\n", ""), "\r", "")
		if dec, err := base64.StdEncoding.DecodeString(clean); err == nil && len(dec) > 0 && dec[0] == '{' {
			s = string(dec)
		} else if i, j := strings.Index(s, "{"), strings.LastIndex(s, "}"); i >= 0 && j > i {
			s = s[i : j+1]
		}
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(s), &obj); err != nil {
		return nil, errors.New("配置不是合法的 JSON 对象")
	}
	cfg := &TVConfig{Source: source}
	cfg.Spider, _ = obj["spider"].(string)
	cfg.Wallpaper, _ = obj["wallpaper"].(string)

	for _, item := range asSlice(obj["sites"]) {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		key, api := asString(m["key"]), asString(m["api"])
		if key == "" || api == "" {
			continue
		}
		st := Site{
			Key:         key,
			Name:        asString(m["name"]),
			Type:        asInt(m["type"]),
			Api:         api,
			Jar:         asString(m["jar"]),
			Searchable:  asBool(m["searchable"]),
			QuickSearch: asBool(m["quickSearch"]),
			Flag:        asInt(m["playUrl"]),
		}
		// ext 可能是字符串，也可能是对象/数组
		switch v := m["ext"].(type) {
		case string:
			st.Ext = v
		case nil:
		default:
			if b, err := json.Marshal(v); err == nil {
				st.Ext = string(b)
			}
		}
		cfg.Sites = append(cfg.Sites, st)
	}

	for _, item := range asSlice(obj["parses"]) {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		u := asString(m["url"])
		if u == "" {
			continue
		}
		cfg.Parses = append(cfg.Parses, ParseLine{Name: asString(m["name"]), Type: asInt(m["type"]), URL: u})
	}

	for _, item := range asSlice(obj["lives"]) {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		u := asString(m["url"])
		if u == "" {
			continue
		}
		cfg.Lives = append(cfg.Lives, LiveSource{Name: asString(m["name"]), URL: u})
	}
	if len(cfg.Sites) == 0 {
		return nil, errors.New("配置里没有可用的站点（sites 为空）")
	}
	return cfg, nil
}

// ---------- 站点请求 ----------

// jarPath 把配置里的 spider 地址转成本地 jar 路径（容器内已预置 guard 爬虫）
func (cfg *TVConfig) spiderClass(s Site) string {
	return "com.github.catvod.spider." + strings.TrimPrefix(s.Api, "csp_")
}

// jarSpiderURL：容器内不下载远端 jar，统一用预置的 guard-spiders
func (cfg *TVConfig) jarSpiderURL() string {
	return cfg.Spider
}

func (s Site) listURL(params map[string]string) string {
	q := url.Values{}
	for k, v := range params {
		if v != "" {
			q.Set(k, v)
		}
	}
	sep := "?"
	if strings.Contains(s.Api, "?") {
		sep = "&"
	}
	return s.Api + sep + q.Encode()
}

func (cfg *TVConfig) home(s Site) (*HomeResult, error) {
	if s.IsSpider() {
		obj, err := xtvdCall(cfg.Spider, s, "homeContent", map[string]any{"filter": true})
		if err != nil {
			return nil, err
		}
		return normalizeHome(obj), nil
	}
	if s.Type == 0 || s.Type == 1 || strings.HasPrefix(s.Api, "http") {
		obj, err := getJSON(s.Api + "?ac=list")
		if err != nil {
			return nil, err
		}
		return normalizeHome(obj), nil
	}
	return nil, errors.New("这个站点类型网页版暂不支持")
}

func (cfg *TVConfig) category(s Site, tid string, page int) (*HomeResult, error) {
	if s.IsSpider() {
		obj, err := xtvdCall(cfg.Spider, s, "categoryContent", map[string]any{
			"tid": tid, "pg": strconv.Itoa(page), "filter": true, "extend": map[string]string{},
		})
		if err != nil {
			return nil, err
		}
		return normalizeHome(obj), nil
	}
	obj, err := getJSON(s.listURL(map[string]string{"ac": "detail", "t": tid, "pg": strconv.Itoa(page)}))
	if err != nil {
		return nil, err
	}
	return normalizeHome(obj), nil
}

func (cfg *TVConfig) search(s Site, wd string) ([]Vod, error) {
	if s.IsSpider() {
		obj, err := xtvdCall(cfg.Spider, s, "searchContent", map[string]any{"key": wd, "quick": false})
		if err != nil {
			return nil, err
		}
		return vodsFrom(obj), nil
	}
	obj, err := getJSON(s.listURL(map[string]string{"ac": "detail", "wd": wd}))
	if err != nil {
		return nil, err
	}
	return vodsFrom(obj), nil
}

func (cfg *TVConfig) detail(s Site, id string) (*Vod, error) {
	if s.IsSpider() {
		obj, err := xtvdCall(cfg.Spider, s, "detailContent", map[string]any{"ids": []string{id}})
		if err != nil {
			return nil, err
		}
		v := vodsFrom(obj)
		if len(v) == 0 {
			return nil, errors.New("详情为空")
		}
		return &v[0], nil
	}
	obj, err := getJSON(s.listURL(map[string]string{"ac": "detail", "ids": id}))
	if err != nil {
		return nil, err
	}
	v := vodsFrom(obj)
	if len(v) == 0 {
		return nil, errors.New("详情为空")
	}
	return &v[0], nil
}

// playerContent 返回可播放地址；needParse 表示还得走解析接口
func (cfg *TVConfig) playerURL(s Site, flag, epURL string) (string, bool, error) {
	if s.IsSpider() {
		obj, err := xtvdCall(cfg.Spider, s, "playerContent", map[string]any{
			"flag": flag, "id": epURL, "vipFlags": []string{},
		})
		if err != nil {
			return "", false, err
		}
		u := asString(obj["url"])
		if u == "" {
			u = asString(obj["j"])
		}
		if u == "" {
			return "", false, errors.New("这个站点没给出播放地址")
		}
		return u, asInt(obj["parse"]) == 1, nil
	}
	if epURL == "" {
		return "", false, errors.New("没有播放地址")
	}
	return epURL, s.Flag == 1, nil
}

// resolveParse 用配置里的 JSON 解析接口把网页地址解析成直链
func (cfg *TVConfig) resolveParse(pageURL string) (string, error) {
	for _, p := range cfg.Parses {
		if p.Type != 1 || p.URL == "" {
			continue
		}
		u := p.URL + pageURL
		obj, err := getJSON(u)
		if err != nil {
			continue
		}
		if v := asString(obj["url"]); strings.HasPrefix(v, "http") {
			return v, nil
		}
	}
	return "", errors.New("没有可用的解析接口（可在配置里补 parses）")
}

// ---------- xtvd 桥 ----------

type callReq struct {
	Spider string         `json:"spider"`
	Site   map[string]any `json:"site"`
	Method string         `json:"method"`
	Args   map[string]any `json:"args"`
}

func xtvdCall(spider string, s Site, method string, args map[string]any) (map[string]any, error) {
	site := map[string]any{"key": s.Key, "api": s.Api}
	if s.Ext != "" {
		site["ext"] = s.Ext
	}
	body, _ := json.Marshal(callReq{Spider: spider, Site: site, Method: method, Args: args})
	resp, err := httpClient.Post(xtvdBase+"/call", "application/json", strings.NewReader(string(body)))
	if err != nil {
		return nil, fmt.Errorf("解析引擎没响应：%v", err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<20))
	var wrap struct {
		OK    bool   `json:"ok"`
		Data  string `json:"data"`
		Error string `json:"error"`
	}
	if err := json.Unmarshal(raw, &wrap); err != nil {
		return nil, errors.New("解析引擎返回的不是 JSON")
	}
	if !wrap.OK {
		msg := wrap.Error
		if msg == "" {
			msg = "站点解析失败"
		}
		return nil, errors.New(msg)
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(wrap.Data), &obj); err != nil {
		return nil, errors.New("站点返回结构不认识")
	}
	return obj, nil
}

func getJSON(u string) (map[string]any, error) {
	b, err := fetchBytes(u)
	if err != nil {
		return nil, err
	}
	var obj map[string]any
	if err := json.Unmarshal(b, &obj); err != nil {
		return nil, errors.New("站点返回的不是 JSON")
	}
	return obj, nil
}

// ---------- 标准化 ----------

func normalizeHome(obj map[string]any) *HomeResult {
	r := &HomeResult{Page: 1}
	r.Page = asInt(obj["page"])
	if r.Page == 0 {
		r.Page = 1
	}
	r.PageCount = asInt(obj["pagecount"])
	classArr := asSlice(obj["class"])
	if len(classArr) == 0 {
		// 加密源压缩格式：a=[{a:分类id,b:分类名}]
		classArr = asSlice(obj["a"])
		for _, c := range classArr {
			m, ok := c.(map[string]any)
			if !ok {
				continue
			}
			id, name := asString(m["a"]), asString(m["b"])
			if id != "" && name != "" {
				r.Class = append(r.Class, Category{ID: id, Name: name})
			}
		}
	}
	for _, c := range classArr {
		m, ok := c.(map[string]any)
		if !ok {
			continue
		}
		id := asString(m["type_id"])
		if id == "" {
			id = asString(m["typeId"])
		}
		name := asString(m["type_name"])
		if name == "" {
			name = asString(m["typeName"])
		}
		if id != "" && name != "" {
			r.Class = append(r.Class, Category{ID: id, Name: name})
		}
	}
	r.List = vodsFrom(obj)
	return r
}

func vodsFrom(obj map[string]any) []Vod {
	// 加密源压缩格式：b=[{a:分类,b:id,c:片名,d:封面,e:备注,f:年份,g:地区,h:演员,i:导演,j:简介,k:线路,l:选集}]
	if arr := asSlice(obj["b"]); len(arr) > 0 {
		if m, ok := arr[0].(map[string]any); ok && asString(m["c"]) != "" {
			var out []Vod
			for _, item := range arr {
				v, ok := item.(map[string]any)
				if !ok {
					continue
				}
				id, name := asString(v["b"]), asString(v["c"])
				if id == "" || name == "" {
					continue
				}
				vod := Vod{
					ID: id, Name: name, Pic: imgPath(asString(v["d"])), Remarks: asString(v["e"]),
					TypeName: asString(v["a"]), Year: asString(v["f"]), Area: asString(v["g"]),
					Actor: asString(v["h"]), Director: asString(v["i"]), Content: asString(v["j"]),
				}
				attachPlay(&vod, asString(v["k"]), asString(v["l"]))
				out = append(out, vod)
			}
			if len(out) > 0 {
				return out
			}
		}
	}
	var out []Vod
	for _, item := range asSlice(obj["list"]) {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		id := asString(m["vod_id"])
		name := asString(m["vod_name"])
		if id == "" || name == "" {
			continue
		}
		v := Vod{
			ID:       id,
			Name:     name,
			Pic:      imgPath(asString(m["vod_pic"])),
			Remarks:  asString(m["vod_remarks"]),
			TypeName: asString(m["type_name"]),
			Content:  stripTags(asString(m["vod_content"])),
			Year:     asString(m["vod_year"]),
			Area:     asString(m["vod_area"]),
			Actor:    asString(m["vod_actor"]),
			Director: asString(m["vod_director"]),
		}
		attachPlay(&v, asString(m["vod_play_from"]), asString(m["vod_play_url"]))
		out = append(out, v)
	}
	return out
}

// imgPath 把封面转成本站图片代理，顺便处理 "@Referer=…@User-Agent=…" 这类防盗链后缀
func imgPath(raw string) string {
	if !strings.HasPrefix(raw, "http") {
		return raw
	}
	return "/img?u=" + url.QueryEscape(raw)
}

// splitHeaders 拆出 url 里内嵌的 Referer / User-Agent（TVBox 源常见写法）
func splitHeaders(raw string) (string, map[string]string) {
	h := map[string]string{}
	parts := strings.Split(raw, "@")
	u := parts[0]
	for _, p := range parts[1:] {
		if strings.HasPrefix(p, "Referer=") {
			h["Referer"] = strings.TrimPrefix(p, "Referer=")
		} else if strings.HasPrefix(p, "User-Agent=") {
			h["User-Agent"] = strings.TrimPrefix(p, "User-Agent=")
		}
	}
	return u, h
}

var tagRe = regexp.MustCompile(`<[^>]+>`)

func stripTags(s string) string {
	return strings.TrimSpace(tagRe.ReplaceAllString(strings.ReplaceAll(s, "&nbsp;", " "), ""))
}

func asSlice(v any) []any {
	if a, ok := v.([]any); ok {
		return a
	}
	return nil
}

func asString(v any) string {
	switch t := v.(type) {
	case string:
		return t
	case float64:
		return strconv.FormatFloat(t, 'f', -1, 64)
	case int:
		return strconv.Itoa(t)
	case json.Number:
		return t.String()
	case bool:
		if t {
			return "1"
		}
		return "0"
	}
	return ""
}

func asInt(v any) int {
	switch t := v.(type) {
	case float64:
		return int(t)
	case int:
		return t
	case string:
		n, _ := strconv.Atoi(t)
		return n
	case bool:
		if t {
			return 1
		}
	}
	return 0
}

func asBool(v any) bool {
	switch t := v.(type) {
	case bool:
		return t
	case string:
		return t != "" && t != "0" && t != "false"
	case float64:
		return t != 0
	}
	return false
}

// attachPlay 把 vod_play_from / vod_play_url 拆成线路与剧集
func attachPlay(v *Vod, from, urls string) {
	if from == "" || urls == "" {
		return
	}
	sep := "$$$"
	if !strings.Contains(from, "$$$") {
		sep = ","
	}
	v.PlayFrom = strings.Split(from, sep)
	for _, g := range strings.Split(urls, sep) {
		var eps []Episode
		for _, seg := range strings.Split(g, "#") {
			seg = strings.TrimSpace(seg)
			if seg == "" {
				continue
			}
			if i := strings.Index(seg, "$"); i >= 0 {
				eps = append(eps, Episode{Name: seg[:i], URL: seg[i+1:]})
			} else {
				eps = append(eps, Episode{Name: "播放", URL: seg})
			}
		}
		v.PlayURLs = append(v.PlayURLs, eps)
	}
}
