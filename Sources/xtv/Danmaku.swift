import Foundation

// MARK: - 弹幕 API 客户端（LogVar 类弹幕服务）
// 用法：填 API 基础地址（含 token），如 https://bwm.cc.cd/dm
// 流程：POST /{token}/api/v2/match（fileName=片名）→ episodeId
//       GET  /{token}/api/v2/comment/{episodeId}?format=xml → 弹幕 XML
//       XML 转 ass → mpv --sub-file 叠加显示

struct DanmakuMatch: Codable {
    let episodeId: Int
    let animeId: Int
    let animeTitle: String
    let episodeTitle: String
}

struct DanmakuMatchResp: Codable {
    let isMatched: Bool
    let matches: [DanmakuMatch]
}

/// 弹幕库搜索：条目与集
struct DanmakuAnime: Codable, Identifiable {
    let animeId: Int
    let animeTitle: String
    let type: String?
    var id: Int { animeId }
}

struct DanmakuEpisode: Codable, Identifiable {
    let episodeId: Int
    let episodeTitle: String
    var id: Int { episodeId }
}

struct DanmakuEpisodeGroup: Codable {
    let animeTitle: String
    let episodes: [DanmakuEpisode]?
}

struct DanmakuAnimeResp: Codable { let animes: [DanmakuAnime]? }
struct DanmakuEpisodeResp: Codable { let animes: [DanmakuEpisodeGroup]? }

/// 弹幕链路的失败原因要能区分，否则界面上只剩一句"没有弹幕"
enum DanmakuError: LocalizedError {
    case notConfigured
    case request(String)
    case noMatch(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "未配置弹幕接口（设置 → 配置源 → 弹幕 API）"
        case .request(let m):
            return "弹幕接口请求失败：\(m)"
        case .noMatch(let name):
            return "弹幕库没有匹配到「\(name)」"
        case .empty:
            return "匹配到了但返回的弹幕是空的"
        }
    }
}

enum DanmakuClient {
    /// 内置默认源（LogVar/danmu_api 公共实例的 /dm 路径），不填任何配置也能出弹幕
    static let defaultBase = "https://bwm.cc.cd/dm"
    /// 用片名匹配弹幕，返回集数一致的 episodeId；没匹配返回 nil
    /// 同一个片名常常匹配到多集（甚至同名不同版本的剧），只挑集数对得上的那条，
    /// 对不上宁可不出弹幕，也不要把第 5 集的弹幕盖到第 1 集上。
    static func match(base: String, fileName: String, episode: String? = nil) async throws -> Int? {
        let url = "\(base.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/v2/match"
        guard let u = URL(string: url) else { throw DanmakuError.request("地址非法：\(url)") }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = 30
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["fileName": fileName])
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw DanmakuError.request("match HTTP \(code)")
        }
        let d = try JSONDecoder().decode(DanmakuMatchResp.self, from: data)
        guard d.isMatched, !d.matches.isEmpty else { return nil }
        guard let ep = episode, let want = EpisodeParser.parse(ep)?.number else {
            // 片名里没集号（电影、或源给的集名是 "HD"）：没法校验，只能取第一条
            return d.matches.first?.episodeId
        }
        // 集号明确对不上的排除；集号认不出来的候选在多条结果时也排除——
        // 宁可这一集没弹幕，也不要把别的剧/别的集的弹幕盖上来
        let sameEpisode = d.matches.filter { m in
            EpisodeParser.parse(m.episodeTitle)?.number == want
        }
        guard !sameEpisode.isEmpty else { return nil }
        if sameEpisode.count == 1 { return sameEpisode[0].episodeId }
        // 多条来源（iqiyi/qq/bilibili）时优先片名一致的
        let wantTitle = normalizeTitle(fileName)
        if let exact = sameEpisode.first(where: { normalizeTitle($0.animeTitle) == wantTitle }) {
            return exact.episodeId
        }
        return sameEpisode.first?.episodeId
    }

    /// 比片名时把季/集/画质这些噪声去掉，只留主体
    private static func normalizeTitle(_ s: String) -> String {
        var t = s
        let strips: [String] = [
            #"[（(【\[〔][^）)】\]〕]*[）)】\]〕]"#,
            #"(?i)[Ss]\d{1,2}\s*[._\-\s]?\s*[Ee]\d{1,4}"#,
            #"第\s*[0-9一二三四五六七八九十两]{1,3}\s*[集话期回]"#,
            #"(?i)season\s*0*\d{1,2}"#,
            #"(?<![A-Za-z0-9])(HD|UHD|4K|8K|1080P|720P|2160P|国语|粤语|中字|中英|TC|TS|HDTV|WEB-DL|蓝光|高清|from\s+\w+)(?![A-Za-z0-9])"#,
        ]
        for p in strips { t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression) }
        return t.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .lowercased()
    }

    // MARK: 手动搜索（自动匹配失败时自己挑）

    enum SearchError: LocalizedError {
        case bad(String)
        var errorDescription: String? { if case .bad(let m) = self { return m }; return nil }
    }

    /// 按关键词搜番剧/剧集条目
    static func searchAnime(base: String, keyword: String) async throws -> [DanmakuAnime] {
        var comp = URLComponents(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/v2/search/anime")
        comp?.queryItems = [URLQueryItem(name: "keyword", value: keyword)]
        guard let u = comp?.url else { throw SearchError.bad("搜索地址非法") }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            throw SearchError.bad("搜索 HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        return (try? JSONDecoder().decode(DanmakuAnimeResp.self, from: data))?.animes ?? []
    }

    /// 按番剧标题取它的集列表
    static func searchEpisodes(base: String, animeTitle: String) async throws -> [DanmakuEpisodeGroup] {
        var comp = URLComponents(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/v2/search/episodes")
        comp?.queryItems = [URLQueryItem(name: "anime", value: animeTitle)]
        guard let u = comp?.url else { throw SearchError.bad("搜索地址非法") }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            throw SearchError.bad("选集 HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)")
        }
        return (try? JSONDecoder().decode(DanmakuEpisodeResp.self, from: data))?.animes ?? []
    }

    /// 拉取弹幕 XML 文本
    static func commentXML(base: String, episodeId: Int) async throws -> String? {
        let url = "\(base.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/v2/comment/\(episodeId)?format=xml"
        guard let u = URL(string: url) else { throw DanmakuError.request("地址非法：\(url)") }
        var r = URLRequest(url: u); r.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw DanmakuError.request("comment HTTP \(code)")
        }
        return String(data: data, encoding: .utf8)
    }

    /// 采集站的 vod.name 经常是「片名 + 剧情简介/画质标签」的拼接串，
    /// 直接拿去匹配命中率很低。这里先洗出干净剧名，再拼 `剧名 SxxEyy`。
    /// 该弹幕服务（danmu_api）只认这种写法，「第01集」匹配不到；
    /// 脏全串放最后，前面的候选命中就不必发它。
    static func candidates(vodName: String, episode: String) -> [String] {
        let raw = vodName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }

        // 集号优先从 episode 取，episode 是空/无意义（如 "HD"）时退回从片名里找
        let tag = EpisodeParser.parse(episode) ?? EpisodeParser.parse(raw)
        let seasonNo = tag?.season ?? EpisodeParser.parse(raw)?.season ?? 1
        let number = tag?.number

        // 洗剧名：去括号补充说明 → 去 SxxEyy / 第N集 / 第N季 / Season N → 去画质语言标签
        var clean = raw
        let strips: [String] = [
            #"[（(【\[〔][^）)】\]〕]*[）)】\]〕]"#,
            #"(?i)[Ss]\d{1,2}\s*[._\-\s]?\s*[Ee]\d{1,4}"#,
            #"(?<![A-Za-z0-9])[Ee][Pp]?[\s._\-]?0*\d{1,3}(?![0-9])"#,
            #"第\s*[0-9一二三四五六七八九十两]{1,3}\s*[集话期回]"#,
            #"第\s*[0-9一二三四五六七八九十两]{1,3}\s*季"#,
            #"(?i)season\s*0*\d{1,2}"#,
            #"(?<![A-Za-z0-9])(HD|UHD|4K|8K|1080P|720P|2160P|国语|粤语|中字|中英|TC|TS|HDTV|WEB-DL|蓝光|高清)(?![A-Za-z0-9])"#,
        ]
        for p in strips {
            clean = clean.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        clean = clean.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 剧名变体：纯中文拼接串取首段（「理想之城 工人围堵…」→「理想之城」），
        // 英文片名有空格，不能随便截
        var titles: [String] = []
        let firstSeg = clean.split(separator: " ").first.map(String.init) ?? ""
        let splitLooksLikeTitle = !firstSeg.isEmpty && firstSeg != clean
            && firstSeg.count >= 2 && firstSeg.allSatisfy(isCJK)
        if splitLooksLikeTitle {
            titles.append(firstSeg)
            titles.append(clean)
        } else if !clean.isEmpty {
            titles.append(clean)
        }
        if titles.isEmpty { titles.append(raw) }
        if !raw.isEmpty, !titles.contains(raw) { titles.append(raw) }

        var list: [String] = []
        for t in titles {
            if let n = number {
                list.append("\(t) S\(String(format: "%02ld", seasonNo))E\(String(format: "%02ld", n))")
            }
            list.append(t)
        }

        var seen = Set<String>()
        var out: [String] = []
        for s in list {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.count >= 2, !seen.contains(t) else { continue }
            seen.insert(t)
            out.append(t)
        }
        return out
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }

    /// 完整流程：片名 → 弹幕 ass 文件路径（写到临时目录）
    /// 弹幕缓存：同一条片子重复播放不必再走一次匹配 + 下载（真接口一次要 10 秒上下）
    private static let cacheTTL: TimeInterval = 3 * 24 * 3600

    private static func cacheFile(_ key: String) -> String? {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("xtv/danmaku", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return dir.appendingPathComponent(String(h, radix: 16)).path
    }

    /// 整条链路（多个候选 × 匹配 + 下载）的总预算，超了就别再等，弹幕是锦上添花
    private static let totalBudget: TimeInterval = 45
    /// 源出过错就歇一会儿，别每条片子都去撞一次
    private static var breakerUntil: [String: Date] = [:]
    private static let breakerCoolDown: TimeInterval = 10 * 60

    static func fetchAss(base: String, fileName: String, episode: String) async throws -> String {
        let (xml, eid) = try await fetchXML(base: base, fileName: fileName, episode: episode)
        let ass = DanmakuAss.convert(xml: xml)
        guard !ass.isEmpty else { throw DanmakuError.empty }
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-danmaku-\(eid).ass")
        try ass.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }

    /// 只取原始 XML（缓存 XML 而不是 ass）：面板里改字号/速度/透明度时要用同一份数据重排
    static func fetchXML(base: String, fileName: String, episode: String) async throws -> (xml: String, episodeId: Int) {
        let base = base.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { throw DanmakuError.notConfigured }
        if let until = breakerUntil[base], Date() < until {
            throw DanmakuError.request("该弹幕源刚失败过，\(Int(until.timeIntervalSinceNow / 60) + 1) 分钟后重试")
        }
        let cacheKey = "\(base)|\(fileName)|\(episode)"
        if let cp = cacheFile(cacheKey + "|xml"), isFresh(cp, ttl: cacheTTL),
           let txt = try? String(contentsOfFile: cp, encoding: .utf8), !txt.isEmpty {
            return (txt, Int((cp as NSString).lastPathComponent.prefix(8), radix: 16) ?? 0)
        }
        // 上次确认"匹配不到"的片子，一天内不再重跑候选
        if let np = cacheFile(cacheKey + "|none"), isFresh(np, ttl: 24 * 3600) {
            throw DanmakuError.noMatch(fileName)
        }

        let deadline = Date().addingTimeInterval(totalBudget)
        let tries = candidates(vodName: fileName, episode: episode)
        var lastRequestError: Error?
        var lastEmpty = false
        var hitRequestError = false
        for name in tries {
            if Date() > deadline { break }
            do {
                guard let eid = try await match(base: base, fileName: name, episode: episode) else { continue }
                guard let xml = try await commentXML(base: base, episodeId: eid) else { continue }
                // 某个候选匹配到了但弹幕为空，不代表后面的候选也没有，继续试
                guard !DanmakuAss.convert(xml: xml).isEmpty else { lastEmpty = true; continue }
                if let cp = cacheFile(cacheKey + "|xml") { try? xml.write(toFile: cp, atomically: true, encoding: .utf8) }
                return (xml, eid)
            } catch let e as DanmakuError {
                // 请求类错误继续试下一个候选（源偶尔抽风），全部失败再抛
                if case .request = e { lastRequestError = e; hitRequestError = true; continue }
                throw e
            } catch {
                lastRequestError = error
                hitRequestError = true
                continue
            }
        }
        if hitRequestError, lastRequestError != nil, lastEmpty == false {
            breakerUntil[base] = Date().addingTimeInterval(breakerCoolDown)
        }
        if let e = lastRequestError { throw e }
        if lastEmpty { throw DanmakuError.empty }
        if let np = cacheFile(cacheKey + "|none") {
            try? "none".write(toFile: np, atomically: true, encoding: .utf8)
        }
        throw DanmakuError.noMatch(tries.first ?? fileName)
    }

    private static func isFresh(_ path: String, ttl: TimeInterval) -> Bool {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attr[.modificationDate] as? Date else { return false }
        return Date().timeIntervalSince(mtime) < ttl
    }
}

// MARK: - B 站弹幕 XML → ass 转换

// MARK: - 弹幕外观（播放界面里的「弹幕设置」面板直接改这些，改完立即重排）

struct DanmakuStyle: Equatable {
    var delay: Double = 0          // 秒，正数＝弹幕整体延后
    var fontSize: Double = 25      // 普通弹幕(源 size 25)的像素字号
    var outline: Double = 2        // 描边粗细
    var spacing: Double = 1.0      // 行距倍数
    var speed: Double = 1.0        // 滚动速度倍数
    var opacity: Double = 1.0      // 不透明度
    var area: Double = 1.0         // 显示区域占画面高度
    var top: Double = 0            // 显示区域起点（从画面顶部算，占画面高度比例，0~0.8）
    var font: String = "PingFang SC"
    var showScroll = true
    var showTop = true
    var showBottom = true

    enum Keys {
        static let delay = "xtv.dmDelay", fontSize = "xtv.dmFontSize", outline = "xtv.dmOutline"
        static let spacing = "xtv.dmSpacing", speed = "xtv.dmSpeed", opacity = "xtv.dmOpacity"
        static let area = "xtv.dmArea", font = "xtv.dmFont", top = "xtv.dmTop"
        static let showScroll = "xtv.dmShowScroll", showTop = "xtv.dmShowTop", showBottom = "xtv.dmShowBottom"
    }

    static func load() -> DanmakuStyle {
        let d = UserDefaults.standard
        var s = DanmakuStyle()
        if d.object(forKey: Keys.delay) != nil { s.delay = d.double(forKey: Keys.delay) }
        if d.object(forKey: Keys.fontSize) != nil { s.fontSize = d.double(forKey: Keys.fontSize) }
        // 旧版默认 40 是「按 40 归一」的基准，换算法后会被沿用成 40px，这里做一次迁移
        if s.fontSize > 72 { s.fontSize = 25; d.set(25.0, forKey: Keys.fontSize) }
        if d.object(forKey: Keys.outline) != nil { s.outline = d.double(forKey: Keys.outline) }
        if d.object(forKey: Keys.spacing) != nil { s.spacing = d.double(forKey: Keys.spacing) }
        if d.object(forKey: Keys.speed) != nil { s.speed = d.double(forKey: Keys.speed) }
        if d.object(forKey: Keys.opacity) != nil { s.opacity = d.double(forKey: Keys.opacity) }
        if d.object(forKey: Keys.area) != nil { s.area = d.double(forKey: Keys.area) }
        if d.object(forKey: Keys.top) != nil { s.top = d.double(forKey: Keys.top) }
        s.top = min(max(s.top, 0), 0.8)
        if let f = d.string(forKey: Keys.font), !f.isEmpty { s.font = f }
        if d.object(forKey: Keys.showScroll) != nil { s.showScroll = d.bool(forKey: Keys.showScroll) }
        if d.object(forKey: Keys.showTop) != nil { s.showTop = d.bool(forKey: Keys.showTop) }
        if d.object(forKey: Keys.showBottom) != nil { s.showBottom = d.bool(forKey: Keys.showBottom) }
        return s
    }

    func save() {
        let d = UserDefaults.standard
        d.set(delay, forKey: Keys.delay)
        d.set(fontSize, forKey: Keys.fontSize)
        d.set(outline, forKey: Keys.outline)
        d.set(spacing, forKey: Keys.spacing)
        d.set(speed, forKey: Keys.speed)
        d.set(opacity, forKey: Keys.opacity)
        d.set(area, forKey: Keys.area)
        d.set(top, forKey: Keys.top)
        d.set(font, forKey: Keys.font)
        d.set(showScroll, forKey: Keys.showScroll)
        d.set(showTop, forKey: Keys.showTop)
        d.set(showBottom, forKey: Keys.showBottom)
    }
}

struct DanmakuItem {
    let time: Double
    let mode: Int
    let size: Int
    let color: Int
    let text: String
}

enum DanmakuAss {
    private static let itemRegex = try? NSRegularExpression(pattern: #"<d p="([^"]+)">([^<]*)</d>"#)

    /// 解析一次即可缓存；拖滑块时只需重新 render
    static func parse(xml: String) -> [DanmakuItem] {
        guard let re = itemRegex else { return [] }
        let ns = xml as NSString
        var items: [DanmakuItem] = []
        items.reserveCapacity(4096)
        for m in re.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            guard let pr = Range(m.range(at: 1), in: xml),
                  let tr = Range(m.range(at: 2), in: xml) else { continue }
            let p = xml[pr].split(separator: ",")
            guard p.count >= 4, let time = Double(p[0]), let mode = Int(p[1]),
                  let size = Int(p[2]), let color = Int(p[3]),
                  (1...6).contains(mode) else { continue }   // 7/8 高级弹幕位置由脚本决定，跳过
            let text = decodeEntities(String(xml[tr]).trimmingCharacters(in: .whitespacesAndNewlines))
            guard !text.isEmpty else { continue }
            items.append(DanmakuItem(time: time, mode: mode, size: size, color: color, text: text))
        }
        return items.sorted { $0.time < $1.time }
    }

    /// 排版。延迟不在这里处理，交给 mpv 的 sub-delay；改延迟不需要调用本函数。
    /// `aspect` 是当前视频画面的宽高比：PlayRes 必须跟画面一致，否则 libass 会把
    /// 16:9 的坐标系拉伸到 4:3 画面上，弹幕就会跑出画面。
    static func render(items: [DanmakuItem], style: DanmakuStyle, aspect: Double = 16.0 / 9.0) -> String {
        guard !items.isEmpty else { return "" }

        let aspectR = min(max(aspect, 0.6), 3.2)
        let playH = 1080.0
        let playW = (playH * aspectR).rounded()
        let base = min(max(style.fontSize, 14), 72)          // 普通弹幕(源 size 25)的像素字号
        let spacing = min(max(style.spacing, 1.0), 2.0)      // 只放大不压缩
        let pitch = base * 1.3 * spacing                     // 行高即轨道间距
        let fsCap = pitch / 1.25                             // 单条字号上限，保证不跨行

        // 显示区域：起点从画面顶部按比例下移，高度按剩余空间截断
        let topRatio = min(max(style.top, 0), 0.8)
        let top0 = playH * topRatio + 8
        let usableH = playH * min(max(style.area, 0.15), 1.0 - topRatio)
        let laneCount = max(1, Int((usableH - top0) / pitch))
        let topN = min(3, laneCount / 4)
        let bottomN = min(3, laneCount / 4)
        let scrollN = laneCount - topN - bottomN             // laneCount ≥ 1 时恒 ≥ 1
        func laneY(_ k: Int) -> Double { top0 + Double(k) * pitch }

        // 速度按画面宽度等比缩放：窄画面（4:3 老片）不会显得飞快
        let speed = 260.0 * (playW / 1920.0) * min(max(style.speed, 0.5), 2.0)  // 像素/秒
        let fixedHold = 4.5
        var topFree = [Double](repeating: 0, count: topN)
        var bottomFree = [Double](repeating: 0, count: bottomN)
        var scrollFree = [Double](repeating: 0, count: scrollN)

        let aa = String(format: "%02X", Int((1 - min(max(style.opacity, 0.1), 1.0)) * 255))
        let outline = String(format: "%.1f", min(max(style.outline, 0), 5))
        let fontName = style.font.replacingOccurrences(of: ",", with: " ")
        let header = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: \(Int(playW))
        PlayResY: \(Int(playH))
        ScaledBorderAndShadow: yes
        WrapStyle: 2

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Danmaku,\(fontName),\(Int(base)),&H\(aa)FFFFFF,&H\(aa)FFFFFF,&H\(aa)000000,&H\(aa)000000,0,0,0,0,100,100,0,0,1,\(outline),0,7,0,0,0,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """

        var lines: [String] = []
        lines.reserveCapacity(items.count)
        var dropped = 0

        for it in items {
            let t = it.time
            let fs = Int(min(max(Double(it.size) * base / 25.0, 12), fsCap).rounded())
            // ASS 颜色是 &HBBGGRR&，XML 给的是 0xRRGGBB，必须换序
            let rgb = it.color & 0xFFFFFF
            let color = String(format: "\\c&H%02X%02X%02X&", rgb & 0xFF, (rgb >> 8) & 0xFF, (rgb >> 16) & 0xFF)
            // 花括号和反斜杠会被 libass 当成覆盖标签，必须替换
            let text = it.text
                .replacingOccurrences(of: "\\", with: "＼")
                .replacingOccurrences(of: "{", with: "｛")
                .replacingOccurrences(of: "}", with: "｝")
                .replacingOccurrences(of: "\n", with: " ")
            let start = time(t)

            switch it.mode {
            case 4: // 底部固定：从最底行往上找
                guard style.showBottom,
                      let i = firstFree(bottomFree, at: t, reversed: true) else { dropped += 1; continue }
                bottomFree[i] = t + fixedHold
                let y = laneY(laneCount - bottomN + i)
                lines.append("Dialogue: 0,\(start),\(time(t + fixedHold)),Danmaku,,0,0,0,,{\\an8\\pos(\(Int(playW / 2)),\(y))\(color)\\fs\(fs)}\(text)")
            case 5: // 顶部固定
                guard style.showTop,
                      let i = firstFree(topFree, at: t) else { dropped += 1; continue }
                topFree[i] = t + fixedHold
                let y = laneY(i)
                lines.append("Dialogue: 0,\(start),\(time(t + fixedHold)),Danmaku,,0,0,0,,{\\an8\\pos(\(Int(playW / 2)),\(y))\(color)\\fs\(fs)}\(text)")
            default: // 滚动
                guard style.showScroll,
                      let i = firstFree(scrollFree, at: t) else { dropped += 1; continue }
                let w = textWidth(text, size: fs)
                // 上一条的尾巴离开右边缘（w / speed 秒）即可放下一条，同速不会追尾
                scrollFree[i] = t + w / speed + 0.15
                let dur = (playW + w) / speed
                let y = laneY(topN + i)
                lines.append("Dialogue: 0,\(start),\(time(t + dur)),Danmaku,,0,0,0,,{\\an7\\move(\(Int(playW)),\(y),\(-Int(w)),\(y))\(color)\\fs\(fs)}\(text)")
            }
        }

        if dropped > 0 {
            LogStore.shared.info("弹幕", "布局", "轨道满了丢弃 \(dropped) 条，避免压字")
        }
        return header + lines.joined(separator: "\n") + "\n"
    }

    /// 返回第一条在 t 时刻空闲的轨道；reversed 时从下往上找
    private static func firstFree(_ free: [Double], at t: Double, reversed: Bool = false) -> Int? {
        let order = reversed ? Array(free.indices.reversed()) : Array(free.indices)
        return order.first { free[$0] <= t }
    }

    private static func textWidth(_ s: String, size: Int) -> Double {
        var w = 0.0
        let f = Double(size)
        for ch in s {
            w += ch.isASCII ? f * 0.62 : f * 1.08
        }
        return max(80, w + 12)
    }

    /// 兼容旧调用方；新代码请用 parse + render
    static func convert(xml: String, style: DanmakuStyle = DanmakuStyle.load(), aspect: Double = 16.0 / 9.0) -> String {
        render(items: parse(xml: xml), style: style, aspect: aspect)
    }

    /// 秒 → ass 时间 H:MM:SS.cc
    private static func time(_ s: Double) -> String {
        let t = max(0, Int(s * 100))
        let cc = t % 100, sec = (t / 100) % 60, min = (t / 6000) % 60, hr = t / 360000
        return String(format: "%d:%02d:%02d.%02d", hr, min, sec, cc)
    }
    /// 正则解析不会自动解 XML 实体，弹幕里 @某人、<3、&quot; 很常见，必须手动还原
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        let named = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                     ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")]
        for (k, v) in named { t = t.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: #"&#(x?)([0-9A-Fa-f]+);"#) {
            let ns = t as NSString
            var out = ""
            var cursor = 0
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                let hex = !ns.substring(with: m.range(at: 1)).isEmpty
                let digits = ns.substring(with: m.range(at: 2))
                if let code = UInt32(digits, radix: hex ? 16 : 10), let u = Unicode.Scalar(code) {
                    out.append(Character(u))
                }
                cursor = m.range.location + m.range.length
            }
            if cursor < ns.length { out += ns.substring(from: cursor) }
            t = out
        }
        return t
    }
}
