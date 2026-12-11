# xtv

TVBox 客户端，支持 macOS、Windows、Android、Android TV 四个平台。

导入 TVBox 配置 json，左侧选站点或直播源，浏览、搜索、选集、播放。macOS / Windows 版自带解析引擎、JRE 与 mpv，解压即用，不需要另外装 Java 或 mpv。

## 下载

最新版本见 [Releases](https://github.com/mlx48/xtv/releases)。每个版本四个包，版本号一致：

| 平台 | 文件 |
| --- | --- |
| macOS | `xtv-mac-x.y.z.dmg` |
| Windows | `xtv-win-x.y.z.zip`（解压后双击 `启动 xtv.bat`） |
| Android | `xtv-android-x.y.z.apk` |
| Android TV | `xtv-androidtv-x.y.z.apk`（带 LAUNCHER 与 LEANBACK 双入口） |
| Docker | `docker pull ghcr.io/mlx48/xtv-web:x.y.z`（离线包：`xtv-docker-x.y.z.tar.gz`） |

Android 两个包是 debug 签名，安装时需允许未知来源。

## 功能

- 导入 TVBox 配置（在线链接或本地 json），站点列表、分类浏览、搜索、分页
- 详情页、多线路、选集、观看历史（海报墙）、断点续播、自动连播
- 直播源（m3u / txt）
- jar 爬虫，含 Guard 加密源（预解包，随包分发）
- 双播放内核：系统内核（HLS / MP4 / TS，HDR10 / Dolby Vision / EAC3 硬解）与内置 mpv（MKV / AVI / RMVB / FLV 及全部常见封装）
- 调用第三方播放器（VLC / IINA / Infuse / Movist / QuickTime）
- Emby 客户端：登录、海报墙、继续观看、最近添加、筛选排序、剧集页、断点续播、进度回传
- 网盘 Cookie：夸克 / UC / 115 / 百度扫码登录
- 播放信息面板：码率、分辨率、编码、动态范围、下载速度、音轨与字幕切换
- 弹幕：对接自己的弹幕 API，按片名+集数自动匹配，支持本地 ass / srt
- 聚合搜索：全站并行、同名合并、源健康度

## 使用

**Docker（网页版）**：

```bash
docker run -d --name xtv-web -p 8080:8080 -v xtv-data:/data ghcr.io/mlx48/xtv-web:0.0.9
```

浏览器打开 `http://<宿主机IP>:8080`。镜像自带解析引擎与 JRE，源列表与设置存在 `xtv-data` 卷。不想联网拉镜像就用 Release 里的 `xtv-docker-x.y.z.tar.gz`（`docker load -i` 后同样跑），仓库里也可以 `docker compose up -d --build` 本地构建。

**导入配置**：首次启动只有一个输入框，粘贴 TVBox 配置 json 地址，或选择本地文件。

**配置中心**：「设置 → 网盘 → 配置中心」读写爬虫自己的参数（`Wex_quark_cookie`、`Wex_pan115_cookie` 等）。只对认这套参数的站点有效；需要服务器地址的 DIY / 网盘类采集站，桌面端暂不支持。

**网盘 Cookie**：多数站点是网盘资源，未登录只能浏览，点播放会提示 Cookie 未配置。在「设置 → 网盘」扫码登录，Cookie 写入爬虫的 preferences。

**Emby**：侧栏「Emby」下新增服务器，填地址、用户名、密码。Emby 片源多为 HEVC / 杜比视界，播放会自动走 mpv 内核。

**弹幕**：程序不内置弹幕源，也不附带任何接口地址，需要自己准备弹幕 API（含 token），在「设置 → 配置源 → 弹幕 API」里填入。留空则不出弹幕。

## 更新记录

**0.0.9**

- Emby 详情页重做：背景图 + 海报、评分分级时长类型、完整简介
- Emby 详情页新增媒体信息：分辨率、编码、帧率、码率、容器、文件大小、逐条音轨（编码/声道/语言/码率/默认标记）、字幕列表
- 演职员拆成导演、编剧、演员三部分，演员横滑带角色名
- 新增 Docker 网页版镜像

**0.0.8**

- 观看历史改为侧栏单个入口，点开在右侧以海报墙展示，带进度条、继续播放、单条删除与清空

**0.0.7**

- 修复：网盘站点全部线路播放失败（解析引擎缺 `getApplicationInfo`，抛 `NoSuchMethodError`）
- 修复：网盘原画提示「Go 多线程未在启动阶段初始化完成」，桌面端改用 Java 多线程
- 修复：设置 → 网盘 切换平台后网页不重新加载，一直停在上一家网盘
- 修复：启动时自动替换版本不一致的残留解析引擎，避免改了代码还在跑旧进程
- 新增：播放时鼠标晃动，顶部条会显示当前片名
- 新增：缺网盘 Cookie 时提示直接点名是哪一家，并可一键打开对应登录页

**0.0.6**

- 修复：播放页浮层改独立子窗口，选集面板的 × 可正常关闭；Esc 与「收起」同样可关闭
- 修复：面板关闭统一走原生按钮，避免点击错位

**0.0.5**

- Emby 详情页重做：副标题、元信息、类型出品、简介、演员、版本切换
- 海报点击进入详情页，不再直接播放
- 新增配置中心（读写爬虫 preferences）
- Android 拆分 phone / tv 两个包

**0.0.4**

- Emby 客户端重写：继续观看、最近添加、海报墙、筛选排序、进度回传
- 播放浮层深色化，鼠标晃动出现、静置自动收
- 新增 Windows 包
- 应用图标

## 开发

```bash
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build   # 编译前端
bash scripts/make_app.sh <ver>     # macOS：.app + dmg
bash scripts/make_win.sh <ver>     # Windows：zip
cd android && gradle assemblePhoneDebug assembleTvDebug   # Android 两包
```

解析引擎在 `sidecar/`（Java），网页服务在 `server/`（Go），安卓原生工程在 `android/`。