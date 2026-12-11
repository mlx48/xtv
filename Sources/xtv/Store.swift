import Foundation
import Combine
import AppKit

@MainActor
final class AppStore: ObservableObject {
    @Published var configs: [TVConfig] = []
    @Published var sourceURLs: [String] = [] {
        didSet { UserDefaults.standard.set(sourceURLs, forKey: "xtv.sources") }
    }
    /// 每个配置源是什么形态（JSON / JS），显示在设置页，方便判断兼容性
    @Published var sourceKinds: [String: String] = UserDefaults.standard.dictionary(forKey: "xtv.sourceKinds") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(sourceKinds, forKey: "xtv.sourceKinds") }
    }
    @Published var selectedSite: Site?
    @Published var selectedEmby: EmbyServer?
    @Published var selectedLiveSource: LiveSource?
    @Published var customLives: [LiveSource] = UserDefaults.standard.loadLives()
    @Published var liveChannels: [LiveChannel] = []
    @Published var home = HomeResult()
    @Published var categoryVods: [Vod] = []
    @Published var selectedCategory: VodCategory?
    @Published var searchResults: [Vod]?
    @Published var searchText = ""
    @Published var busy = false
    @Published var statusMessage = ""
    @Published var errorMessage: String?
    /// 报错里点名缺哪个网盘 Cookie 时，弹窗多给一颗「去登录」按钮
    @Published var pendingCloud: CloudSite?
    /// 点了「去登录」要拉起的网盘登录窗口
    @Published var openCloudLogin: CloudSite?
    @Published var detailVod: Vod?
    @Published var page = 1
    @Published var sidecarReady = false

    // 聚合搜索（借鉴 LibreTV：全站并行、逐站出结果、同名合并）
    @Published var aggActive = false
    /// 侧栏「观看历史」按钮选中时，右栏显示海报墙
    @Published var showHistory = false
    @Published var aggGroups: [AggGroup] = []
    @Published var aggDone = 0
    @Published var aggTotal = 0
    @Published var aggSearching = false
    @Published var aggKeyword = ""
    @Published var aggFailCount = 0
    private var aggCache: [String: (date: Date, groups: [AggGroup])] = [:]
    private var aggRun = 0

    // 观看历史（mpv IPC 记进度，断点续播）
    @Published var history: [HistoryEntry] = HistoryEntry.load()
    private var playSession = 0

    var currentConfig: TVConfig? {
        guard let site = selectedSite else { return configs.first }
        return configs.first { $0.sites.contains(where: { $0.key == site.key }) }
    }

    init() {
        // 播放窗口里的选集面板点了某一集 → 这里取真实地址并换片
        PlaybackSession.shared.onSwitch = { [weak self] idx in
            Task { await self?.switchEpisode(to: idx) }
        }
        PlayerWindow.shared.onFailure = { [weak self] msg in
            // 自动换线路期间不弹窗，只在状态栏提示；全部失败后由 play() 统一弹一次
            guard let self else { return }
            if self.busy { self.statusMessage = msg.components(separatedBy: "\n")[0] }
            else { self.errorMessage = msg }
        }
        sourceURLs = UserDefaults.standard.stringArray(forKey: "xtv.sources") ?? []
        Task {
            for url in sourceURLs { await addSource(url: url, silent: true) }
            await bootSidecar()
        }
    }

    func bootSidecar() async {
        do {
            try await Sidecar.shared.start()
            sidecarReady = true
            statusMessage = "解析引擎已就绪"
        } catch {
            sidecarReady = false
            statusMessage = "解析引擎未启动：\(error.localizedDescription)"
        }
    }

    func addSource(url: String, silent: Bool = false) async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            // JSON 配置与 JS 接口共存：`.js.md5` 先还原成真地址，再按内容判定形态
            let target = JSConfigLoader.resolve(trimmed)
            let data = try await Net.get(target)
            let text = String(data: data, encoding: .utf8) ?? ""
            let kind = JSConfigLoader.kind(ofURL: target, body: text)
            var cfg: TVConfig
            switch kind {
            case .json:
                cfg = try TVConfig.parse(data: data, sourceURL: trimmed)
            case .js:
                if JSConfigLoader.isHostSpecific(text) {
                    throw NSError(domain: "xtv", code: 23, userInfo: [NSLocalizedDescriptionKey:
                        "这是给 HawkPlayer / FantaPlayer 那类宿主定制的 JS 接口（脚本里调 Dart 桥），桌面上跑不了；同一个站换 JSON 配置就能用"])
                }
                cfg = try JSConfigLoader.config(fromJS: text, sourceURL: trimmed)
            case .hostSpecific:
                throw NSError(domain: "xtv", code: 24, userInfo: [NSLocalizedDescriptionKey: "这个接口需要专用宿主程序"])
            }
            sourceKinds[trimmed] = kind.label
            configs.removeAll { $0.sourceURL == trimmed }
            configs.append(cfg)
            if !sourceURLs.contains(trimmed) { sourceURLs.append(trimmed) }
            statusMessage = "已加载 \(cfg.sites.count) 个站点 / \(cfg.lives.count) 个直播源"
            // 预载 spider jar
            if !cfg.spider.isEmpty {
                Task {
                    do {
                        try await Sidecar.shared.start()
                        sidecarReady = true
                        try await Sidecar.shared.loadSpider(cfg.spider)
                        await MainActor.run { self.statusMessage = "爬虫引擎已加载：\(cfg.sites.count) 站点可用" }
                    } catch {
                        await MainActor.run { self.statusMessage = "爬虫加载失败：\(error.localizedDescription)" }
                    }
                }
            }
        } catch {
            if !silent { errorMessage = "源加载失败：\(error.localizedDescription)" }
        }
    }

    func removeSource(_ url: String) {
        sourceURLs.removeAll { $0 == url }
        configs.removeAll { $0.sourceURL == url }
        if let s = selectedSite, currentConfig == nil { selectedSite = nil }
    }

    /// 从本地文件导入配置
    func addLocalSource(fileURL: URL) async {
        busy = true
        defer { busy = false }
        do {
            let data = try Data(contentsOf: fileURL)
            let cfg = try TVConfig.parse(data: data, sourceURL: fileURL.lastPathComponent)
            configs.append(cfg)
            statusMessage = "已导入 \(fileURL.lastPathComponent)：\(cfg.sites.count) 站点 / \(cfg.lives.count) 直播源"
            if !cfg.spider.isEmpty {
                Task {
                    do {
                        try await Sidecar.shared.start()
                        sidecarReady = true
                        try await Sidecar.shared.loadSpider(cfg.spider)
                    } catch { }
                }
            }
        } catch {
            errorMessage = "文件导入失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 站点内容

    func openHistory() {
        showHistory = true
        aggActive = false
        selectedEmby = nil
        selectedLiveSource = nil
        selectedSite = nil
    }

    func select(site: Site) async {
        showHistory = false
        selectedSite = site
        selectedLiveSource = nil
        selectedEmby = nil
        aggActive = false
        searchResults = nil
        detailVod = nil
        home = HomeResult()
        categoryVods = []
        selectedCategory = nil
        page = 1
        busy = true
        defer { busy = false }
        do {
            home = try await loadHome(site: site)
            if let first = home.categories.first {
                await select(category: first)
            }
        } catch {
            let why = Self.friendly(error, site: site)
            errorMessage = "\(site.name) 加载失败：\(why)"
            pendingCloud = Self.missingCloudCookie(why)
            LogStore.shared.error("加载", site.name, why)
        }
    }

    /// Guard 加密源等已知限制，给出可读提示
    static func friendly(_ error: Error, site: Site? = nil) -> String {
        let msg = error.localizedDescription
        let api = site?.api.lowercased() ?? ""
        // Emby 类采集站：桌面端跑不了，引导到原生 Emby
        if api.contains("emby") {
            return "这个「\(site?.name ?? "Emby")」是配置里的采集站，桌面端跑不了。\n真正的 Emby 服务器请到「设置 → Emby」添加：主机 + 端口 + 用户名 + 密码。"
        }
        if api.contains("alist") || api.contains("webdav") || api.contains("diyvod") || api.contains("panconfig") || api.contains("mypan") {
            return "这个「\(site?.name ?? "该站")」是 DIY/网盘类采集站，需要先在配置中心填服务器信息，桌面端暂不支持。"
        }
        // 点名缺哪家网盘 Cookie：先把这一句说清楚，别再拿「配置中心」糊人
        if let cloud = missingCloudCookie(msg) {
            return "缺\(cloud.name)网盘 Cookie，这部片的线路要从\(cloud.name)网盘取文件。\n点下面的「去登录\(cloud.name)网盘」，在弹出的网页里登录后按「提取 Cookie」，再回来重新播放。\n引擎原文：\(msg)"
        }
        if msg.contains("配置中心") || msg.contains("还没有配置") || msg.contains("远程配置未初始化") || msg.contains("DiyVod") || msg.contains("AppV7") {
            return "这个站点需要额外的站点参数（配置中心）才能用。\n引擎原文：\(msg)"
        }
        if msg.contains("Cookie") || msg.contains("cookie") || msg.contains("登录") {
            return msg + "\n\n（到「设置 → 网盘」里登录对应网盘，再回到这里点播放）"
        }
        if msg.contains("ClassNotFoundException") || msg.contains("NoClassDefFoundError") {
            return "该站的爬虫依赖桌面环境不具备的安卓组件，暂时跑不起来。"
        }
        if msg.contains("DexNative") || msg.contains("wexguard") || msg.contains("UnsatisfiedLink") {
            return "该站的爬虫依赖安卓 native 库，桌面环境下无法加载。"
        }
        return msg
    }

    /// 引擎报错里点得出「缺哪家网盘的 Cookie」就返回那一家，认不出返回 nil
    static func missingCloudCookie(_ text: String) -> CloudSite? {
        let m = text.lowercased()
        guard m.contains("cookie") || m.contains("登录") else { return nil }
        if m.contains("baidu") || m.contains("百度") { return .baidu }
        if m.contains("quark") || m.contains("夸克") { return .quark }
        if m.contains("ucpan") || m.contains("drive.uc") || m.contains("uc网盘") { return .uc }
        if m.contains("115") { return .pan115 }
        return nil
    }

    func loadHome(site: Site) async throws -> HomeResult {
        if site.isSpider {
            let obj = try await Sidecar.shared.invoke(site: site, spiderURL: spiderURL(for: site), method: "homeContent", args: ["filter": true])
            return VodParser.parseList(obj)
        } else if site.type == 0 || site.type == 1 {
            return try await MacCMSClient(api: site.api).home()
        }
        throw NSError(domain: "xtv", code: 20, userInfo: [NSLocalizedDescriptionKey: "暂不支持的站点类型 \(site.type)"])
    }

    func select(category: VodCategory) async {
        selectedCategory = category
        aggActive = false
        page = 1
        searchResults = nil
        busy = true
        defer { busy = false }
        do {
            categoryVods = try await loadCategory(tid: category.id, page: 1)
        } catch {
            errorMessage = "分类加载失败：\(error.localizedDescription)"
        }
    }

    func loadMore() async {
        guard let cat = selectedCategory, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let next = page + 1
            let more = try await loadCategory(tid: cat.id, page: next)
            if !more.isEmpty {
                categoryVods += more
                page = next
            }
        } catch { /* 翻页失败静默 */ }
    }

    func loadCategory(tid: String, page: Int) async throws -> [Vod] {
        guard let site = selectedSite else { return [] }
        if site.isSpider {
            let obj = try await Sidecar.shared.invoke(site: site, spiderURL: spiderURL(for: site), method: "categoryContent",
                                                      args: ["tid": tid, "pg": String(page), "filter": true, "extend": [String: String]()])
            return VodParser.vods(from: obj)
        } else {
            return try await MacCMSClient(api: site.api).category(tid: tid, page: page).list
        }
    }

    func search() async {
        guard let site = selectedSite, !searchText.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            if site.isSpider {
                let obj = try await Sidecar.shared.invoke(site: site, spiderURL: spiderURL(for: site), method: "searchContent",
                                                          args: ["key": searchText, "quick": false])
                searchResults = VodParser.vods(from: obj)
            } else {
                searchResults = try await MacCMSClient(api: site.api).search(searchText)
            }
            if searchResults?.isEmpty == true { statusMessage = "没有搜到「\(searchText)」" }
        } catch {
            errorMessage = "搜索失败：\(error.localizedDescription)"
        }
    }

    func openDetail(_ vod: Vod) async {
        guard let site = selectedSite else { return }
        busy = true
        defer { busy = false }
        do {
            var full: Vod?
            if site.isSpider {
                let obj = try await Sidecar.shared.invoke(site: site, spiderURL: spiderURL(for: site), method: "detailContent",
                                                          args: ["ids": [vod.id]])
                full = VodParser.vods(from: obj).first
            } else {
                full = try await MacCMSClient(api: site.api).detail(id: vod.id).first
            }
            detailVod = full ?? vod
        } catch {
            errorMessage = "详情加载失败：\(error.localizedDescription)"
        }
    }

    /// 解析出真正可播的地址与请求头（选集按钮与外部播放器共用）
    func resolvePlayTarget(episode: Episode, flag: String, vod: Vod) async throws -> (url: String, headers: [String: String]) {
        guard let site = selectedSite else { throw NSError(domain: "xtv", code: 1, userInfo: [NSLocalizedDescriptionKey: "未选择站点"]) }
        var playURL = episode.url
        var headers: [String: String] = [:]
        if site.isSpider {
            let obj = try await Sidecar.shared.invoke(site: site, spiderURL: spiderURL(for: site), method: "playerContent",
                                                      args: ["flag": flag, "id": episode.url, "vipFlags": [String]()])
            let parse = (obj["parse"] as? Int) ?? 0
            let compactURL = (obj["j"] as? String) ?? ""
            if let url = (obj["url"] as? String) ?? (compactURL.isEmpty ? nil : compactURL), !url.isEmpty {
                playURL = url
            } else if let msg = obj["i"] as? String, !msg.isEmpty {
                // 爬虫返回的失败原因（如网盘未登录 / Cookie 失效）
                throw NSError(domain: "xtv", code: 21, userInfo: [NSLocalizedDescriptionKey: msg])
            } else {
                throw NSError(domain: "xtv", code: 22, userInfo: [NSLocalizedDescriptionKey: "该集没有解析出播放地址"])
            }
            if let h = obj["header"] as? [String: String] { headers = h }
            else if let h = (obj["header"] as? String) ?? (obj["d"] as? String), let d = h.data(using: .utf8),
                    let ho = try? JSONSerialization.jsonObject(with: d) as? [String: String] { headers = ho }
            if parse == 1 {
                statusMessage = "正在走解析线路…"
                if let resolved = await ParseResolver.resolve(pageURL: playURL, parses: currentConfig?.parses ?? []) {
                    playURL = resolved
                } else {
                    throw NSError(domain: "xtv", code: 2, userInfo: [NSLocalizedDescriptionKey: "该线路需要网页嗅探解析，暂不支持"])
                }
            }
        } else if playURL.contains("youku") || playURL.contains("iqiyi") || playURL.contains("qq.com") || playURL.contains("mgtv") {
            if let resolved = await ParseResolver.resolve(pageURL: playURL, parses: currentConfig?.parses ?? []) {
                playURL = resolved
            }
        }
        // 统一走本地代理（同 LibreTV / TVBox）：重写分片、过滤广告、剥离图片伪装外壳
        playURL = Self.viaProxy(playURL, headers: headers)
        return (playURL, headers)
    }

    /// 把 http(s) 播放地址包进 127.0.0.1:9978 代理；已是代理地址则不动
    static func viaProxy(_ url: String, headers: [String: String]) -> String {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return url }
        if url.hasPrefix("http://127.0.0.1:9978") { return url }
        var comps = URLComponents(string: "http://127.0.0.1:9978/proxy")!
        var items = [URLQueryItem(name: "url", value: url)]
        if let ua = headers["User-Agent"] { items.append(URLQueryItem(name: "ua", value: ua)) }
        if let r = headers["Referer"] { items.append(URLQueryItem(name: "referer", value: r)) }
        comps.queryItems = items
        return comps.url?.absoluteString ?? url
    }

    /// 线路尝试顺序：当前线路优先，其余按原顺序跟上（网页平台线路排最后）
    private func flagOrder(vod: Vod, startFlag: String) -> [Int] {
        // playFrom 与 playURLs 理论上等长，但采集站偶尔给出不等长的数据：
        // 这里统一按较短的截断，避免取下标越界（旧实现在 playFrom 较短时会崩）。
        let n = min(vod.playFrom.count, vod.playURLs.count)
        guard n > 0 else { return [] }
        let flags = Array(vod.playFrom.prefix(n))
        var order: [Int] = []
        if let cur = flags.firstIndex(of: startFlag) { order.append(cur) }
        for i in 0..<n where !order.contains(i) {
            if !vod.playURLs[i].isEmpty { order.append(i) }
        }
        // 网页地址（爱奇艺/腾讯/优酷等）没有解析器，放最后
        let webKeys = ["iqiyi", "v.qq.com", "youku", "mgtv", "bilibili"]
        let isWeb: (Int) -> Bool = { i in
            guard i >= 0 && i < flags.count else { return false }
            let f = flags[i].lowercased()
            return webKeys.contains { f.contains($0) }
        }
        return order.filter { !isWeb($0) } + order.filter { isWeb($0) }
    }

    func play(episode: Episode, flag: String, vod: Vod, engine: PlayerEngine? = nil) async {
        busy = true
        defer { busy = false }
        playSession += 1
        let session = playSession
        var lastReason = ""
        let order = flagOrder(vod: vod, startFlag: flag)
        guard !order.isEmpty else {
            errorMessage = "这部片没有可用的播放线路（源数据异常），换一个源试试。"
            return
        }
        for (n, idx) in order.enumerated() {
            guard idx < vod.playURLs.count, !vod.playURLs[idx].isEmpty else { continue }
            let f = vod.playFrom[idx]
            // 换线路时尽量找同名那一集，找不到就用第一集
            let ep = vod.playURLs[idx].first { $0.name == episode.name } ?? vod.playURLs[idx][0]
            if n > 0 { statusMessage = "「\(flag)」播不了，正在试「\(f)」…" }
            do {
                let t = try await resolvePlayTarget(episode: ep, flag: f, vod: vod)
                statusMessage = "正在播放：\(vod.name) \(ep.name)（\(f)）"
                // 断点续播：上次看到 15s 以后、且离结尾还有 30s 以上，就从上次位置继续
                let siteKey = selectedSite?.key ?? ""
                let h = history.first { $0.siteKey == siteKey && $0.vodID == vod.id && $0.epName == ep.name }
                var startAt = 0.0
                if let h, h.pos > 15, h.duration - h.pos > 30 { startAt = h.pos }
                let ok = await PlayerWindow.shared.playAndWait(url: t.url,
                                                              title: "\(vod.name) · \(ep.name)",
                                                              headers: t.headers,
                                                              engine: engine,
                                                              startAt: startAt)
                if ok {
                    // 记下这次播放的会话，播放窗口的选集面板靠它列全集
                    if let ei = vod.playURLs[idx].firstIndex(where: { $0.name == ep.name }) {
                        PlaybackSession.shared.start(vod: vod, flag: f, episodes: vod.playURLs[idx], index: ei)
                    }
                    touchHistory(siteKey: siteKey, vod: vod, ep: ep, flag: f, pos: startAt, duration: h?.duration ?? 0)
                    watchPlayback(session: session, siteKey: siteKey, vod: vod, flag: f, ep: ep)
                    PlayerWindow.shared.loadDanmaku(vodName: vod.name, episode: ep.name)
                    return
                }
                lastReason = PlayerWindow.shared.lastFailure
                // 用户主动关掉播放窗口就不再折腾，其余失败一律试下一条线路
                if PlayerWindow.shared.userClosed { return }
            } catch {
                lastReason = Self.friendly(error)
                LogStore.shared.error("播放", selectedSite?.name ?? "", "\(vod.name) \(ep.name)（\(f)）：\(lastReason)")
                continue
            }
        }
        errorMessage = order.count > 1
            ? "这部片的 \(order.count) 条线路都试过了，都播不了。\n最后一条的原因：\(lastReason)"
            : "播放失败：\(lastReason)"
        pendingCloud = Self.missingCloudCookie(errorMessage ?? "")
        LogStore.shared.error("播放", selectedSite?.name ?? "", "\(vod.name)：\(lastReason)")
    }

    /// 播放中切集：按当前线路取新一集的真实地址，交给播放窗口用 loadfile 换片
    func switchEpisode(to index: Int) async {
        let s = PlaybackSession.shared
        guard let vod = s.vod, index >= 0, index < s.episodes.count else { return }
        let ep = s.episodes[index]
        guard index != s.currentIndex else { return }
        let gen = s.generation
        do {
            let t = try await resolvePlayTarget(episode: ep, flag: s.flag, vod: vod)
            guard gen == s.generation else { return }   // 期间又点了别的集，丢弃
            s.setIndex(index)
            await PlayerWindow.shared.switchTo(url: t.url,
                                               title: "\(vod.name) · \(ep.name)",
                                               headers: t.headers,
                                               vodName: vod.name,
                                               episodeName: ep.name)
            touchHistory(siteKey: selectedSite?.key ?? "", vod: vod, ep: ep, flag: s.flag, pos: 0, duration: 0)
        } catch {
            statusMessage = "切集失败：\(Self.friendly(error))"
        }
    }

    func openInExternalPlayer(_ player: ExternalPlayer, episode: Episode, flag: String, vod: Vod) async {
        busy = true
        defer { busy = false }
        do {
            let t = try await resolvePlayTarget(episode: episode, flag: flag, vod: vod)
            player.open(url: t.url, headers: t.headers)
            statusMessage = "已交给 \(player.name) 播放"
        } catch {
            let why = Self.friendly(error)
            errorMessage = "取播放地址失败：\(why)"
            pendingCloud = Self.missingCloudCookie(why)
        }
    }

    func copyPlayURL(episode: Episode, flag: String, vod: Vod) async {
        busy = true
        defer { busy = false }
        do {
            let t = try await resolvePlayTarget(episode: episode, flag: flag, vod: vod)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(t.url, forType: .string)
            statusMessage = "播放地址已复制"
        } catch {
            let why = Self.friendly(error)
            errorMessage = "取播放地址失败：\(why)"
            pendingCloud = Self.missingCloudCookie(why)
        }
    }

    func spiderURL(for site: Site) -> String {
        site.jar ?? currentConfig?.spider ?? ""
    }

    // MARK: - 直播

    var allLives: [LiveSource] {
        var seen = Set<String>()
        var out: [LiveSource] = []
        for l in configs.flatMap(\.lives) + customLives where !seen.contains(l.url) {
            seen.insert(l.url)
            out.append(l)
        }
        return out
    }

    func addLive(name: String, url: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        let u = url.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty, customLives.allSatisfy({ $0.url != u }) else { return }
        customLives.append(LiveSource(name: n.isEmpty ? "自定义直播" : n, url: u, ua: nil))
        UserDefaults.standard.saveLives(customLives)
        statusMessage = "已添加直播源：\(n)"
    }

    func removeLive(_ live: LiveSource) {
        customLives.removeAll { $0.url == live.url }
        UserDefaults.standard.saveLives(customLives)
    }

    func select(liveSource: LiveSource) async {
        showHistory = false
        selectedLiveSource = liveSource
        selectedSite = nil
        selectedEmby = nil
        aggActive = false
        searchResults = nil
        busy = true
        defer { busy = false }
        do {
            let data = try await Net.get(liveSource.url, ua: liveSource.ua)
            let text = String(data: data, encoding: .utf8) ?? ""
            liveChannels = LiveParser.parse(text)
            statusMessage = "\(liveSource.name)：\(liveChannels.count) 个频道"
        } catch {
            errorMessage = "直播源加载失败：\(error.localizedDescription)"
            LogStore.shared.error("加载", liveSource.name, error.localizedDescription)
        }
    }

    func select(emby: EmbyServer) {
        showHistory = false
        selectedEmby = emby
        selectedSite = nil
        selectedLiveSource = nil
        aggActive = false
        searchResults = nil
        detailVod = nil
    }

    func playLive(_ channel: LiveChannel) {
        guard let url = channel.urls.first else { return }
        PlayerWindow.shared.play(url: Self.viaProxy(url, headers: [:]), title: channel.name, headers: [:])
    }

    // MARK: - 聚合搜索（LibreTV 思路：并行 + 单站死线 + 逐站结算 + 同名合并）

    nonisolated static func normalizeTitle(_ s: String) -> String {
        s.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x4E00 && $0.value <= 0x9FFF) }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
    }

    /// 源健康度：连续失败 3 次的源停用 24 小时（搜索时跳过）
    private func siteBlocked(_ key: String) -> Bool {
        guard let d = UserDefaults.standard.dictionary(forKey: "xtv.siteHealth") as? [String: [String: Double]],
              let rec = d[key] else { return false }
        let fails = rec["fails"] ?? 0
        let last = rec["last"] ?? 0
        return fails >= 3 && Date().timeIntervalSince1970 - last < 86400
    }

    private func recordSite(_ key: String, ok: Bool) {
        var d = (UserDefaults.standard.dictionary(forKey: "xtv.siteHealth") as? [String: [String: Double]]) ?? [:]
        var rec = d[key] ?? [:]
        if ok { rec["fails"] = 0 } else {
            rec["fails"] = (rec["fails"] ?? 0) + 1
            rec["last"] = Date().timeIntervalSince1970
        }
        d[key] = rec
        UserDefaults.standard.set(d, forKey: "xtv.siteHealth")
    }

    func aggregateSearch() async {
        let kw = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty, !configs.isEmpty else { return }
        aggRun += 1
        let run = aggRun
        aggKeyword = kw
        aggActive = true
        aggFailCount = 0
        selectedLiveSource = nil

        // 60s 短缓存：同一关键词直接复用
        if let c = aggCache[kw], Date().timeIntervalSince(c.date) < 60 {
            aggGroups = c.groups; aggDone = 1; aggTotal = 1; aggSearching = false
            return
        }
        aggGroups = []; aggDone = 0; aggSearching = true

        var seen = Set<String>()
        let candidates = configs.flatMap(\.sites).filter { site in
            guard site.isSpider || site.type == 0 || site.type == 1 else { return false }
            guard !siteBlocked(site.key) else { return false }
            if seen.contains(site.key) { return false }
            seen.insert(site.key)
            return true
        }
        aggTotal = candidates.count
        let nkw = Self.normalizeTitle(kw)

        await withTaskGroup(of: (Site, [Vod]?, Bool).self) { group in
            var next = 0
            func launch(_ site: Site) {
                group.addTask { [weak self] in
                    guard let self else { return (site, nil, false) }
                    do {
                        var vods: [Vod]
                        if site.isSpider {
                            let obj = try await Sidecar.shared.invoke(site: site, spiderURL: await self.spiderURL(for: site),
                                                                      method: "searchContent", args: ["key": kw, "quick": false], timeout: 15)
                            vods = VodParser.vods(from: obj)
                        } else {
                            vods = try await MacCMSClient(api: site.api).search(kw)
                        }
                        // 相关性过滤：源站常做分词模糊搜索，只留标题沾边的
                        vods = vods.filter { v in
                            let n = Self.normalizeTitle(v.name)
                            return !n.isEmpty && (n.contains(nkw) || (n.count >= 2 && nkw.contains(n)))
                        }
                        return (site, Array(vods.prefix(20)), true)
                    } catch {
                        return (site, nil, false)
                    }
                }
            }
            while next < min(6, candidates.count) { launch(candidates[next]); next += 1 }
            for await (site, vods, ok) in group {
                if run != aggRun { break }   // 已被新一次搜索取代
                aggDone += 1
                recordSite(site.key, ok: ok)
                if !ok { aggFailCount += 1 }
                if let vods, !vods.isEmpty {
                    mergeAgg(site: site, vods: vods, exact: nkw)
                }
                if next < candidates.count { launch(candidates[next]); next += 1 }
            }
        }
        if run == aggRun {
            aggSearching = false
            aggCache[kw] = (Date(), aggGroups)
            statusMessage = aggGroups.isEmpty
                ? "全站没搜到「\(kw)」"
                : "聚合搜索「\(kw)」：\(aggGroups.count) 部 · \(aggDone - aggFailCount)/\(aggTotal) 站响应"
        }
    }

    private func mergeAgg(site: Site, vods: [Vod], exact: String) {
        for v in vods {
            let key = Self.normalizeTitle(v.name)
            guard !key.isEmpty else { continue }
            if let i = aggGroups.firstIndex(where: { $0.key == key }) {
                if !aggGroups[i].entries.contains(where: { $0.site.key == site.key && $0.vod.id == v.id }) {
                    aggGroups[i].entries.append(AggEntry(site: site, vod: v))
                }
                if aggGroups[i].pic.isEmpty { aggGroups[i].pic = v.pic }
                if aggGroups[i].year.isEmpty { aggGroups[i].year = v.year }
            } else {
                aggGroups.append(AggGroup(key: key, name: v.name, pic: v.pic, year: v.year,
                                          entries: [AggEntry(site: site, vod: v)]))
            }
        }
        // 精确命中排最前，其次源多的，再按名字
        aggGroups.sort { a, b in
            let ae = a.key == exact ? 0 : 1, be = b.key == exact ? 0 : 1
            if ae != be { return ae < be }
            if a.entries.count != b.entries.count { return a.entries.count > b.entries.count }
            return a.name.localizedCompare(b.name) == .orderedAscending
        }
    }

    /// 从聚合结果进某一站的详情
    func openAggEntry(_ e: AggEntry) async {
        selectedSite = e.site
        await openDetail(e.vod)
    }

    // MARK: - 观看历史 / 断点续播 / 自动连播

    func touchHistory(siteKey: String, vod: Vod, ep: Episode, flag: String, pos: Double, duration: Double) {
        let id = siteKey + "|" + vod.id + "|" + ep.name
        history.removeAll { $0.id == id }
        history.insert(HistoryEntry(siteKey: siteKey, vodID: vod.id, vodName: vod.name, epName: ep.name,
                                    epURL: ep.url, flag: flag, pic: vod.pic, pos: pos, duration: duration, date: Date()), at: 0)
        if history.count > 100 { history = Array(history.prefix(100)) }
        HistoryEntry.save(history)
    }

    func removeHistory(_ h: HistoryEntry) {
        history.removeAll { $0.id == h.id }
        HistoryEntry.save(history)
    }

    func resume(_ h: HistoryEntry) async {
        guard let site = configs.flatMap(\.sites).first(where: { $0.key == h.siteKey }) else {
            errorMessage = "这条历史对应的源已不在配置里"
            return
        }
        selectedSite = site
        selectedLiveSource = nil
        aggActive = false
        let ep = Episode(name: h.epName, url: h.epURL)
        var vod = Vod(id: h.vodID, name: h.vodName, pic: h.pic, remarks: "", typeName: "")
        vod.playFrom = [h.flag]
        vod.playURLs = [[ep]]
        await play(episode: ep, flag: h.flag, vod: vod)
    }

    /// 播放成功后守着 mpv：记进度；自然播完自动接下一集
    private func watchPlayback(session: Int, siteKey: String, vod: Vod, flag: String, ep: Episode) {
        Task { [weak self] in
            var lastSave = Date()
            while let self, self.playSession == session {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard self.playSession == session else { return }
                if MPVEngine.shared.pid > 0 {
                    let pos = MPVEngine.shared.pos
                    let dur = MPVEngine.shared.duration
                    if pos > 0, let i = self.history.firstIndex(where: { $0.siteKey == siteKey && $0.vodID == vod.id && $0.epName == ep.name }) {
                        self.history[i].pos = pos
                        if dur > 0 { self.history[i].duration = dur }
                        if Date().timeIntervalSince(lastSave) > 15 {
                            HistoryEntry.save(self.history)
                            lastSave = Date()
                        }
                    }
                } else {
                    HistoryEntry.save(self.history)
                    // 自然播完（End of file）才连播；用户主动退出（Quit）不接
                    if MPVEngine.shared.lastExit == 0, MPVEngine.shared.exitWasEOF,
                       let fi = vod.playFrom.firstIndex(of: flag), fi < vod.playURLs.count,
                       let ei = vod.playURLs[fi].firstIndex(where: { $0.name == ep.name }),
                       ei + 1 < vod.playURLs[fi].count {
                        let next = vod.playURLs[fi][ei + 1]
                        self.statusMessage = "自动连播：\(vod.name) \(next.name)"
                        await self.play(episode: next, flag: flag, vod: vod)
                    }
                    return
                }
            }
        }
    }
}

// MARK: - 聚合搜索 / 历史 数据

struct AggEntry: Identifiable, Hashable {
    let site: Site
    let vod: Vod
    var id: String { site.key + "_" + vod.id }
}

struct AggGroup: Identifiable, Hashable {
    let key: String
    var name: String
    var pic: String
    var year: String
    var entries: [AggEntry]
    var id: String { key }
}

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id: String { siteKey + "|" + vodID + "|" + epName }
    var siteKey: String
    var vodID: String
    var vodName: String
    var epName: String
    var epURL: String
    var flag: String
    var pic: String
    var pos: Double
    var duration: Double
    var date: Date

    static func load() -> [HistoryEntry] {
        guard let d = UserDefaults.standard.data(forKey: "xtv.history"),
              let arr = try? JSONDecoder().decode([HistoryEntry].self, from: d) else { return [] }
        return arr
    }
    static func save(_ list: [HistoryEntry]) {
        if let d = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(d, forKey: "xtv.history")
        }
    }
}

extension UserDefaults {
    func loadLives() -> [LiveSource] {
        guard let arr = array(forKey: "xtv.customLives") as? [[String: String]] else { return [] }
        return arr.compactMap { d in
            guard let u = d["url"], !u.isEmpty else { return nil }
            return LiveSource(name: d["name"] ?? "自定义直播", url: u, ua: (d["ua"]?.isEmpty ?? true) ? nil : d["ua"])
        }
    }
    func saveLives(_ lives: [LiveSource]) {
        set(lives.map { ["name": $0.name, "url": $0.url, "ua": $0.ua ?? ""] }, forKey: "xtv.customLives")
    }
}
