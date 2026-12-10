# xtv

macOS 上的原生 TVBox 播放器。导入 TVBox 配置 json，侧栏选站点或直播源，浏览、搜索、选集、播放。

**自包含**：不依赖 Docker、不依赖外部 Java、不依赖 mpv 安装，整个 app 拷到别的 Mac 直接能跑。

## 启动状态

首次启动是白板：只有一行输入框，粘贴 TVBox 配置 json 链接即可（也支持选择本地 json 文件）。不内置任何源。

## 功能

| 能力 | 状态 |
| --- | --- |
| 导入 TVBox 配置 json（在线 / 本地） | ✅ |
| 站点列表、分类浏览、搜索、分页 | ✅ |
| 详情页、多线路、选集 | ✅ |
| 直播源（m3u / txt） | ✅ |
| jar 爬虫（普通站点） | ✅ |
| jar 爬虫（Guard 加密源，共 98 站点） | ✅ 预解包，随包分发 |
| 系统播放内核 AVFoundation（HLS / MP4 / TS，HDR10 / Dolby Vision / EAC3 硬件解码） | ✅ |
| mpv 内核（MKV / AVI / RMVB / FLV / 全格式，自带解码器与字幕渲染） | ✅ |
| 调用第三方播放器（VLC / IINA / Infuse / Movist / QuickTime） | ✅ |
| 网盘登录（夸克 / UC / 115 / 百度），扫码后自动提取 Cookie | ✅ |
| 原生 Emby 客户端（登录、海报墙、继续观看、筛选排序、选集、断点续播、进度回传） | ✅ |
| 聚合搜索（全站并行 + 同名合并 + 源健康度） | ✅ |
| 观看历史、断点续播、自动连播 | ✅ |
| 播放信息面板（码率 / 音轨切换 / 字幕切换 / 下载速度 / 杜比视界点亮） | ✅ |
| 弹幕（自带弹幕引擎，接口地址需自己填，自动按片名+集数匹配） | ✅ |
| 设置面板（源 / 播放 / 界面 / 网盘 / 数据 / 引擎 / 关于） | ✅ |

## 设置面板

工具栏齿轮（或首屏右上角）打开，七个分区：

- **配置源**：源列表、单源刷新、添加、站点与直播源统计
- **播放**：默认内核（自动 / 系统 / mpv）、是否自动降级、默认外部播放器
- **界面**：卡片大小（紧凑 / 标准 / 大）、网格或横向列表、封面角标开关，改完即时生效
- **网盘**：四个网盘的 Cookie 状态、登录、清除
- **数据**：缓存占用、一键清爬虫缓存 / 网盘登录信息 / 全部配置源
- **引擎**：运行状态、端口、打开日志、重启引擎
- **关于**：版本、架构、组件版本

## 播放内核怎么选

默认 **自动**：先交给系统内核，遇到 MKV 等封装或播放失败时自动降级到内置 mpv。
播放窗口标题栏可手动切换内核，也可「用其他播放器」把当前链接丢给已安装的第三方播放器，或复制链接。
选集按钮右键同样有这几个选项。

系统内核在 Apple Silicon 上走硬件解码，功耗和画质都优于软件解码；mpv 内核用于兜底，代价是 CPU 解码、功耗略高。

## Emby 客户端

侧栏「Emby」下新增服务器，填服务器地址（可带端口与 http/https）、用户名、密码即可登录。交互参照 SenPlayer：

- **首页**：「继续观看」横排（带进度条与剩余时长）+「最近添加」横排 + 媒体库宫格。
- **海报墙**：自适应网格，悬停放大，卡片带进度条、已看角标、评分角标。
- **筛选**：只看未看、类型（题材）、年份、分级，多选组合。
- **排序**：最近添加、最近观看、名称、年份、评分、随机，点击当前项可切升降序。
- **剧集页**：简介 + 「继续第 N 集」+ 标记已看 + 单集列表（每集进度条）。
- **播放记录**：播放开始 / 每 10 秒 / 关闭窗口时向 Emby 回传 `Sessions/Playing*`，下次从上次位置续播。

实现要点：

- 登录走 `AuthenticateByName`，拿到 token 后统一用 `X-Emby-Token` 头请求。
- 播放地址优先取直链 `DirectStreamUrl`，其次 `TranscodingUrl`，兜底 `?static=true`。
- **Emby 播放强制走 mpv 内核**：Emby 大量片源是 HEVC / 杜比视界（DV Profile），系统 AVFoundation 解不动会出现"只有声音没画面"，mpv 自带解码器可正常渲染。
- 海报等图片统一走 `?api_key=<token>` 鉴权。
- 兼容性：部分第三方 Emby 服务端没有 `/Items/Filters` 接口，筛选项自动退回 `/Genres` 与 `/Years`。

## 播放信息面板

mpv 播放时自动在屏幕右侧弹出悬浮信息面板（交互参考 SenPlayer）：

- 视频 / 音频码率、分辨率、编码、动态范围（HDR10 / HLG / 杜比视界 DV / SDR）
- 实时下载速度（cache-speed）
- 音轨列表（点击切换 `aid`）、字幕开关（切换 / 关闭 `sid`）
- 本地弹幕按钮（加载 `.ass` / `.srt`）

数据通过 mpv 的 IPC（`get_property`）实时读取，面板用 NSPanel 置顶悬浮，不影响播放窗口。

## 弹幕

支持自定义弹幕 API，默认就能出弹幕（不填任何配置）。播放成功后在后台异步「匹配片名 → 拉取弹幕 → 转 ass → 送入 mpv」加载，不阻塞播放。

- 默认弹幕 API：`https://bwm.cc.cd/dm`，即 [huangxd-/danmu_api](https://github.com/huangxd-/danmu_api)（LogVar 弹幕 API 服务器）的公共实例，兼容弹弹play 接口规范；这个实例的 token 段就是 `/dm`，不需要再加数字 token。
- 接口：`POST /dm/api/v2/match`（body `{"fileName":"剧名 S01E01"}`）→ `GET /dm/api/v2/comment/{episodeId}?format=xml` → 标准 B 站弹幕 XML → 转 ass。
- **片名必须规范成「剧名 S01E01」**：`第01集`、`第1集 工人围堵众建集团讨薪` 这类写法会返回 `isMatched=false`。采集站的 `vod.name` 常是「片名 + 剧情简介」拼接串，客户端会自动清洗出剧名变体（原名 → 去括号/集数/画质标签 → 拼接串首段），再逐个试「变体 S01E01」和裸变体。
- 集数校验：`match` 可能返回同一集的多条结果，按 `episodeTitle` 里的集号（`第N集` / `S01E01` / `EPn`）挑；对不上就放弃，不猜，避免串集。
- 缓存：转好的 ass 落在 `~/Library/Caches/xtv/danmaku/`，同一条片子 3 天内重复播放直接命中，不再走匹配和下载（该源冷启动首次要十几秒）。
- 在「设置 → 配置源 → 弹幕 API」填自己的弹幕服务地址（danmu_api 之类，含 token），随时生效；「保存并测试」会用《狂飙 S01E01》跑一遍完整链路并显示弹幕条数，「清空」则停止加载弹幕。**程序不内置任何弹幕源，留空就不出弹幕。**
- **弹幕只能叠在 mpv 上**：`auto` 内核现在默认走 mpv（设置 → 播放 → 「弹幕优先用 mpv」，默认开），关掉后 auto 回到系统 AVPlayer，弹幕就不显示了（日志会写明「已取到弹幕但当前不是 mpv 内核」）。
- 本地 `.ass` / `.srt` 弹幕可在播放窗口手动加载。

## 网盘站点

这 98 个站点绝大多数是网盘资源（夸克为主）。**不登录网盘只能浏览，点播放会提示 Cookie 未配置**——这是源本身的要求，TVBox 也一样。

登录路径：`管理源 → 打开登录页 → 选网盘 → 扫码 → 提取 Cookie`。
Cookie 写入爬虫的 SharedPreferences，落在 `~/Library/Caches/xtv/appdata/NewWexFnw_preferences.prefs`。

## 结构

```
xtv.app/Contents/
├── MacOS/xtv                      SwiftUI 前端
└── Resources/
    ├── sidecar/xtvd.jar           解析引擎（本地 HTTP，127.0.0.1:8765）
    ├── sidecar/lib/*.jar          TVBox 依赖（okhttp / gson / jsoup…）
    ├── sidecar/guard/             Guard 加密源的真实实现（预解包）
    ├── jre/                       精简 JRE（jlink，42MB）
    ├── bin/mpv                    mpv 0.42 内核
    └── lib/*.dylib                mpv 的全部依赖库（49 个）
```

## 关于 Guard 加密源

这类源的爬虫用 `assets/wexshinidie.guard` 加密、由 `wexguard_v8.so`（ELF aarch64）在运行时解密，安卓 so 在 macOS 上加载不了。

处理方式：在 Linux/musl 环境里让 native 真实跑一次，把解密产物导出来；实测解密结果与日期无关（两次不同时间解密，产物 md5 一致），因此可以离线解一次、随 app 分发。

产物是 dex，用 enjarify 转 jar（dex2jar 会破坏匿名类，导致 okhttp TrustManager 崩溃），运行时用 `-Xverify:none` 加载。

## 构建

```bash
./scripts/make_app.sh        # 产出 build/xtv.app 与 build/xtv-mac-<版本>.dmg
```

依赖：CommandLineTools（`SDKROOT` 指向 MacOSX26.sdk）、`openjdk@17`（构建期 jlink 与编译解析引擎）、`mpv`（构建期收集内核）。

- `make_app.sh` 会先按源码重编 `sidecar/xtvd.jar`（找不到 javac 就沿用仓库里现成的 jar），再自动调用 `scripts/prepare_mpv.sh` 把 mpv 与依赖库收进 `build/mpv/` 并重写 `@rpath` / `@loader_path`。
- 没有 mpv 也不会中断构建：只是少了 MKV/AVI 等格式的内置兜底。
- 需要换 mpv 来源时：`MPV_SRC=/path/to/mpv ./scripts/prepare_mpv.sh`。

## 运行时路径与环境变量

解析引擎的定位不再依赖任何开发机绝对路径：

| 变量 | 作用 | 默认 |
| --- | --- | --- |
| `XTVD_HOME` | 指定含 `xtvd.jar` 的 sidecar 目录 | 优先用 App 内 `Resources/sidecar` |
| `XTVD_JAVA` | 指定 java 可执行文件 | 优先用 App 内 `Resources/jre/bin/java`，其次 `JAVA_HOME`、homebrew、`/usr/bin/java` |
| `-Dxtvd.cacheTtlMs` | 爬虫包缓存有效期 | 7 天 |
| `-Dxtvd.invokeTimeoutSec` | 单次爬虫调用上限 | 30s（播放 20s、搜索 25s） |

缓存有效期只在**引擎启动后首次加载该源**时判断；同一进程里已加载的爬虫会继续复用（不会中途换类加载器）。源换了包要立刻生效，点设置里的「重启引擎」或重启 App。

## 内置播放代理（127.0.0.1:9978）

很多爬虫会把播放地址包成 `http://127.0.0.1:9978/proxy?do=xxx&url=<真实地址>` —— TVBox 在安卓上靠自己的本地服务转发（补 Referer / UA、把 m3u8 的分片和密钥重写回代理）。桌面端原来没有这个服务，这类地址必然播不了。现在引擎启动时会自动在 9978 起一份同样的代理：

- 自动补 `Referer` / `User-Agent`，透传 `Range`（拖进度条可用）
- 上游 4xx/5xx 原样透传状态码与 `Content-Type`；本地错误统一 `502` + `text/plain`。之前错误被包成 `application/vnd.apple.mpegurl`，播放器会把一段报错文本当成空片单反复重试
- `.m3u8` 文本自动重写：分片、`#EXT-X-KEY` 密钥、`#EXT-X-MAP` 全部转成走代理的绝对地址
- 找不到 url 或弹幕接口（`do=wexautodanmu`）直接返回空列表，不阻塞播放

## 已知限制

- 内置 JRE 与 mpv 均为 **arm64**，Intel Mac 需要重新生成。
- 需要网页嗅探（`parse=1`）的线路未实现，会明确提示。
- 网盘播放速度取决于网盘账号权限，非原画会员会受限。

## 直播源

配置里的 `lives` 会直接出现在侧栏；如果原源失效，可以自己加：设置 → 配置源 → 添加直播源（填 m3u / txt 地址）。程序不内置任何直播源，全部自己加。
自定义直播源存在本地，换版本不丢。

## 已知限制

- **配置中心 / Alist / WebDav / DiyVod 类站点**：这几类站要先在「配置中心」填服务器地址或账号，本站点没做配置中心界面（Emby 已做原生客户端，见上文）。
- **安卓 UI 站（如「配置 | 中心」）**：爬虫内部用 `android.widget.*` 搭界面再取数据，桌面 Java 环境没有这层 UI 框架，跑不起来。98 个站里只有 1 个属于这类。
- **部分「秒播」站的播放地址会 403**：地址能解析出来，但 CDN（如 `vd.wmvbo.com`）直接返回 403，属于源服务器防盗链，不是播放器问题。

## 网页版（Docker）

同一套解析引擎也跑在容器里，浏览器打开就能用，手机/平板/别人的电脑都不用装客户端。

```bash
git clone https://github.com/mlx48/xtv.git && cd xtv
docker compose up -d --build      # 或者直接 docker run -p 8080:8080 ghcr.io/mlx48/xtv-web
```

然后浏览器开 `http://<宿主机IP>:8080`，粘贴自己的 TVBox 配置地址即可（**镜像同样不内置任何源**）。

- 容器里跑两个进程：`xtvd`（Java 解析引擎，8765 / 播放代理 9978，仅监听容器内）和 `xtvweb`（Go 写的网页服务，8080 对外）。
- 源列表、弹幕接口地址存在 `/data/config.json`，用 volume 挂出来就不会随容器删除丢失。
- 播放统一走服务端代理：补 Referer / UA、按 TVBox 规则重写 m3u8 分片地址、过滤广告分片，所以浏览器只能拿到同源地址，不受跨域和防盗链限制。

## 安卓版（Android）

原生 Kotlin + Media3(ExoPlayer)，`android/` 目录。

```bash
cd android && ./gradlew assembleDebug     # 产物 app/build/outputs/apk/debug/app-debug.apk
```

- 两种取数模式：
  - **本机 JSON 源**：直接按 `ac=list` / `ac=detail` 协议采集，不依赖电脑；
  - **远程引擎**（推荐，能跑 jar 源）：点「远程」填电脑上 xtv / Docker / Windows 版的地址（如 `http://192.0.2.10:8080`），所有解析都在电脑上做，手机只拿结果，图片与播放也走服务端代理，所以 jar 加密源、防盗链都能用；
- 播放走 ExoPlayer（mp4 / m3u8），弹幕层是自己写的 Canvas 逐帧渲染，字号 14–72 可调；
- 触屏适配：海报网格按屏宽自适应列数（手机竖屏 3 列，横屏/平板更多），选集格子最小 40pt 高；
- **本机模式不支持 `csp_` 开头的 jar 加密源**：Android 的 DexClassLoader 能加载 dex，但爬虫还依赖整个 TVBox 运行时（`com.github.catvod.crawler.Spider` 等），没有完整运行时跑不起来；遇到会明确提示改用远程引擎。你那份 97 站的源全是 jar 源，所以手机端建议开远程模式。

## Windows 版（免安装 zip）

`packaging/windows/` 里是启动脚本与说明，打包用的是和 Docker 版同一套 Go 服务 + Java 引擎：

```
xtv/
  xtvweb.exe        Go 网页服务（启动时自动拉起下面的 Java 引擎）
  engine/xtvd.jar + lib/ + guard/
  runtime/          自带 JRE 17（不用另外装 Java）
  启动 xtv.bat
```

双击 `启动 xtv.bat`，浏览器自动开 `http://127.0.0.1:8080`，然后自己加源即可。

## iOS 版（源码）

`ios/` 是原生 SwiftUI 工程（XcodeGen 生成 .xcodeproj）：站点 / 搜索 / 详情 / 选集 / AVPlayer + Canvas 弹幕层，
触屏手势双击播放暂停、横竖屏自适应，网格 `.adaptive` 自动列数。

**本机没有 Xcode.app（只有 CommandLineTools），ipa 需要装 Xcode 后才能出**：

```bash
brew install xcodegen && cd ios && ./build.sh ipa
```

产物是未签名 ipa，用 Sideloadly / AltStore 自签安装。iOS 同样只支持 JSON 采集源，理由和安卓一样。

## 版本与发布

**不内置任何源**：点播站点、直播源、弹幕接口一律由用户自己添加，程序里没有预置的公共实例，也没有「一键推荐源」。

从 **v0.0.1** 起，每个版本单独打 tag + GitHub Release 并附安装包，**历史版本全部保留**，只做增量更新，不覆盖旧版本。

macOS 包从 0.0.2 起统一命名为 `xtv-mac-<版本>.dmg`（镜像内含 `xtv-mac.app` 与 Applications 快捷方式），`scripts/make_app.sh` 直接产出。

## 免责声明

本项目仅供技术学习与个人研究使用，**不内置、不提供任何影视源**。侧栏站点来自用户自行导入的 TVBox 配置；`sidecar/guard/guard-spiders.jar` 是第三方 TVBox 生态站点爬虫的运行时依赖，版权归原作者所有。请勿用于任何侵权用途。
