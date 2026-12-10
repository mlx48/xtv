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
        let base = base.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty else { throw DanmakuError.notConfigured }
        if let until = breakerUntil[base], Date() < until {
            throw DanmakuError.request("该弹幕源刚失败过，\(Int(until.timeIntervalSinceNow / 60) + 1) 分钟后重试")
        }
        let cacheKey = "\(base)|\(fileName)|\(episode)"
        if let cp = cacheFile(cacheKey), isFresh(cp, ttl: cacheTTL),
           let txt = try? String(contentsOfFile: cp, encoding: .utf8), !txt.isEmpty {
            return cp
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
                let ass = DanmakuAss.convert(xml: xml)
                // 某个候选匹配到了但弹幕为空，不代表后面的候选也没有，继续试
                guard !ass.isEmpty else { lastEmpty = true; continue }
                let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-danmaku-\(eid).ass")
                try ass.write(toFile: path, atomically: true, encoding: .utf8)
                if let cp = cacheFile(cacheKey) { try? ass.write(toFile: cp, atomically: true, encoding: .utf8) }
                return path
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

enum DanmakuAss {
    /// 解析 <d p="time,mode,size,color,...">text</d> 并转 ass
    static func convert(xml: String) -> String {
        var items: [(time: Double, mode: Int, size: Int, color: Int, text: String)] = []
        let pattern = #"<d p="([^"]+)">([^<]*)</d>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return "" }
        let ns = xml as NSString
        for m in re.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            guard let pRange = Range(m.range(at: 1), in: xml),
                  let tRange = Range(m.range(at: 2), in: xml) else { continue }
            let p = String(xml[pRange]).split(separator: ",")
            let text = String(xml[tRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            if p.count >= 4, let time = Double(p[0]), let mode = Int(p[1]),
               let size = Int(p[2]), let color = Int(p[3]), !text.isEmpty,
               (1...6).contains(mode) {   // 7/8 是高级/代码弹幕，位置由脚本决定，转了会乱位
                items.append((time, mode, size, color, decodeEntities(text)))
            }
        }
        items.sort { $0.time < $1.time }
        guard !items.isEmpty else { return "" }

        var header = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080
        ScaledBorderAndShadow: yes
        WrapStyle: 2

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Danmaku, PingFang SC, 40, &H00FFFFFF, &H00FFFFFF, &H00000000, &H64000000, 0, 0, 0, 0, 100, 100, 0, 0, 1, 2, 0, 2, 10, 10, 10, 1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text

        """

        // 版面分区，互不重叠：顶部固定 3 轨 / 滚动 11 轨 / 底部固定 3 轨
        let topLaneY = [52, 104, 156]
        let rollLaneY = (0..<15).map { 210 + $0 * 44 }
        let bottomLaneY = [1024, 972, 920]
        // 每条轨道记"上一条什么时候飞完"，飞完之前不再进新的，避免压字
        var topFree = [Double](repeating: 0, count: topLaneY.count)
        var rollFree = [Double](repeating: 0, count: rollLaneY.count)
        var bottomFree = [Double](repeating: 0, count: bottomLaneY.count)
        let rollSpeed = 260.0   // 像素/秒，1920 宽大约 7～9 秒飞完一条
        var dropped = 0

        for it in items {
            let start = time(it.time)
            // ASS 的 &HBBGGRR：接口给的十进制颜色是 RGB，必须换序，否则红色弹幕会渲染成绿色
            let rgb = it.color & 0xFFFFFF
            let r = (rgb >> 16) & 0xFF
            let g = (rgb >> 8) & 0xFF
            let b = rgb & 0xFF
            let colorHex = String(format: "&H00%02X%02X%02X&", b, g, r)
            // 花括号和反斜杠必须清掉：{} 会开启 ass 覆盖块，\N \h 这类会被 libass 当控制符
            let text = it.text.replacingOccurrences(of: "\\", with: "＼")
                               .replacingOccurrences(of: "{", with: "｛")
                               .replacingOccurrences(of: "}", with: "｝")
                               .replacingOccurrences(of: "\n", with: " ")
            var line = ""
            switch it.mode {
            case 4: // 底部固定
                guard let lane = bottomFree.firstIndex(where: { $0 <= it.time }) else { dropped += 1; continue }
                bottomFree[lane] = it.time + 4.5
                let end = time(it.time + 4.5)
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\an2\\pos(960,\(bottomLaneY[lane]))\\c\(colorHex)\\fs\(it.size)}\(text)"
            case 5: // 顶部固定
                guard let lane = topFree.firstIndex(where: { $0 <= it.time }) else { dropped += 1; continue }
                topFree[lane] = it.time + 4.5
                let end = time(it.time + 4.5)
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\an8\\pos(960,\(topLaneY[lane]))\\c\(colorHex)\\fs\(it.size)}\(text)"
            default: // 1/2/3/6 等滚动
                let w = textWidth(text, size: it.size)
                let dur = max(4.0, (1920 + w) / rollSpeed)
                guard let lane = rollFree.firstIndex(where: { $0 <= it.time }) else { dropped += 1; continue }
                // 轨道何时能再进一条：前一条的尾巴完全离开右边缘即可，不用等它飞完
                rollFree[lane] = it.time + w / rollSpeed + 0.35
                let end = time(it.time + dur)
                // \an1 左下锚点：\move 的 x 才是文字左边缘，否则默认居中锚点会让半条弹幕在画面外
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\an1\\move(1920,\(rollLaneY[lane]),\(-Int(w)),\(rollLaneY[lane]))\\c\(colorHex)\\fs\(it.size)}\(text)"
            }
            header += line + "\n"
        }
        if dropped > 0 {
            LogStore.shared.info("弹幕", "布局", "轨道满了丢弃 \(dropped) 条，避免压字")
        }
        return header
    }

    /// 估算文字宽度：中文按 1 个字宽、ASCII 按 0.55
    private static func textWidth(_ s: String, size: Int) -> Double {
        var w = 0.0
        for ch in s {
            w += ch.isASCII ? Double(size) * 0.62 : Double(size) * 1.08
        }
        return max(80, w + 12)   // 描边与字距的余量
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
                let hex = ns.substring(with: m.range(at: 1)).isEmpty == false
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

    /// 秒 → ass 时间 H:MM:SS.cc
    private static func time(_ s: Double) -> String {
        let t = max(0, Int(s * 100))
        let cc = t % 100, sec = (t / 100) % 60, min = (t / 6000) % 60, hr = t / 360000
        return String(format: "%d:%02d:%02d.%02d", hr, min, sec, cc)
    }
}