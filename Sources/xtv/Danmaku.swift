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
    /// 用片名匹配弹幕，返回第一个匹配的 episodeId；没匹配返回 nil
    static func match(base: String, fileName: String) async throws -> Int? {
        let url = "\(base.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/v2/match"
        guard let u = URL(string: url) else { throw DanmakuError.request("地址非法：\(url)") }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["fileName": fileName])
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw DanmakuError.request("match HTTP \(code)")
        }
        let d = try JSONDecoder().decode(DanmakuMatchResp.self, from: data)
        return d.isMatched ? d.matches.first?.episodeId : nil
    }

    /// 拉取弹幕 XML 文本
    static func commentXML(base: String, episodeId: Int) async throws -> String? {
        let url = "\(base.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/api/v2/comment/\(episodeId)?format=xml"
        guard let u = URL(string: url) else { throw DanmakuError.request("地址非法：\(url)") }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200...299).contains(h.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw DanmakuError.request("comment HTTP \(code)")
        }
        return String(data: data, encoding: .utf8)
    }

    /// 采集站的 vod.name 经常是「片名 + 剧情简介/画质标签」的拼接串，
    /// 直接拿去匹配命中率很低。这里按「由精确到宽松」生成候选片名。
    static func candidates(vodName: String, episode: String) -> [String] {
        let base = vodName.trimmingCharacters(in: .whitespacesAndNewlines)
        let ep = episode.trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [String] = []
        if !base.isEmpty && !ep.isEmpty { list.append("\(base) \(ep)") }
        if !base.isEmpty { list.append(base) }

        var clean = base
        // 去掉括号里的补充说明：（）() 【】[]
        clean = clean.replacingOccurrences(of: #"[（(【\[][^）)】\]]*[）)】\]]"#,
                                           with: " ", options: .regularExpression)
        // 去掉集数/话数标记
        clean = clean.replacingOccurrences(of: #"\s*第?\s*[0-9]{1,4}\s*[集话期回]"#,
                                           with: " ", options: .regularExpression)
        // 去掉常见画质/语言标签
        clean = clean.replacingOccurrences(of: #"\b(HD|UHD|4K|8K|1080P|720P|2160P|国语|粤语|中字|中英|TC|TS|HDTV|WEB-DL|蓝光|高清)\b"#,
                                           with: " ", options: .regularExpression, range: nil)
        clean = clean.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        clean = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { list.append(clean) }

        // 拼接串通常「片名 空格 简介」，取第一段
        if let first = clean.split(separator: " ").first.map(String.init), first.count >= 2 {
            list.append(first)
        }
        if !base.isEmpty, let firstBase = base.split(separator: " ").first.map(String.init), firstBase.count >= 2 {
            list.append(firstBase)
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

    /// 完整流程：片名 → 弹幕 ass 文件路径（写到临时目录）
    static func fetchAss(base: String, fileName: String, episode: String) async throws -> String {
        guard !base.trimmingCharacters(in: .whitespaces).isEmpty else { throw DanmakuError.notConfigured }
        let tries = candidates(vodName: fileName, episode: episode)
        var lastRequestError: Error?
        for name in tries {
            do {
                guard let eid = try await match(base: base, fileName: name) else { continue }
                guard let xml = try await commentXML(base: base, episodeId: eid) else { continue }
                let ass = DanmakuAss.convert(xml: xml)
                guard !ass.isEmpty else { throw DanmakuError.empty }
                let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("xtv-danmaku-\(eid).ass")
                try ass.write(toFile: path, atomically: true, encoding: .utf8)
                return path
            } catch let e as DanmakuError {
                if case .request = e { lastRequestError = e; break }
                throw e
            } catch {
                lastRequestError = error
                continue
            }
        }
        if let e = lastRequestError { throw e }
        throw DanmakuError.noMatch(tries.first ?? fileName)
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
               let size = Int(p[2]), let color = Int(p[3]), !text.isEmpty {
                items.append((time, mode, size, color, text))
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

        var rollRow = 0      // 滚动弹幕轨道
        var topRow = 0       // 顶部固定轨道
        var bottomRow = 0    // 底部固定轨道

        for it in items {
            let start = time(it.time)
            let colorHex = String(format: "&H00%06X", it.color & 0xFFFFFF)
            let text = it.text.replacingOccurrences(of: "{", with: "｛")
                               .replacingOccurrences(of: "}", with: "｝")
                               .replacingOccurrences(of: "\n", with: " ")
            var line = ""
            switch it.mode {
            case 4: // 底部固定
                let y = 1050 - (bottomRow % 8) * 60
                bottomRow += 1
                let end = time(it.time + 4.5)
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\an2\\pos(960,\(y))\\c\(colorHex)\\fs\(it.size)}\(text)"
            case 5: // 顶部固定
                let y = 50 + (topRow % 8) * 60
                topRow += 1
                let end = time(it.time + 4.5)
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\an8\\pos(960,\(y))\\c\(colorHex)\\fs\(it.size)}\(text)"
            default: // 1/2/3/6 等滚动
                let y = 80 + (rollRow % 14) * 70
                rollRow += 1
                let dur = max(8.0, Double(it.text.count) * 0.22 + 3)
                let end = time(it.time + dur)
                let w = max(120, it.text.count * it.size)
                line = "Dialogue: 0,\(start),\(end),Danmaku,,0,0,0,,{\\move(1920,\(y),-\(w),\(y))\\c\(colorHex)\\fs\(it.size)}\(text)"
            }
            header += line + "\n"
        }
        return header
    }

    /// 秒 → ass 时间 H:MM:SS.cc
    private static func time(_ s: Double) -> String {
        let t = max(0, Int(s * 100))
        let cc = t % 100, sec = (t / 100) % 60, min = (t / 6000) % 60, hr = t / 360000
        return String(format: "%d:%02d:%02d.%02d", hr, min, sec, cc)
    }
}