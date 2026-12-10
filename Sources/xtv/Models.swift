import Foundation

// MARK: - TVBox 配置模型（宽容解析，兼容各种野路子配置）

struct Site: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let type: Int          // 0=xml采集 1=json采集 3=csp爬虫 4=本地
    let api: String
    let ext: String?       // 字符串或 JSON 对象序列化
    let searchable: Bool
    let quickSearch: Bool
    let filterable: Bool
    let jar: String?       // 站点级 jar 覆盖
    let playerType: Int

    var isSpider: Bool { type == 3 && api.hasPrefix("csp_") }
    var spiderClass: String { "com.github.catvod.spider." + String(api.dropFirst(4)) }
    var displayName: String {
        // 去掉装饰 emoji，保留文字
        name.unicodeScalars.filter { !$0.properties.isEmojiPresentation && !$0.properties.isEmoji || $0.value > 0x2FFF && !$0.properties.isEmojiPresentation }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
            .trimmingCharacters(in: .whitespaces)
    }
}

struct LiveChannel: Identifiable, Hashable {
    var id: String { group + "|" + name + "|" + urls.joined() }
    let group: String
    let name: String
    let urls: [String]
}

struct LiveSource: Identifiable, Hashable {
    var id: String { name + url }
    let name: String
    let url: String
    let ua: String?
}

struct ParseLine: Identifiable, Hashable {
    var id: String { name + url }
    let name: String
    let type: Int
    let url: String
}

struct TVConfig {
    var spider: String = ""
    var sites: [Site] = []
    var lives: [LiveSource] = []
    var parses: [ParseLine] = []
    var wallpaper: String = ""
    var sourceURL: String = ""

    /// 宽容解析：支持标准 JSON / base64 包装 / 带 BOM
    static func parse(data: Data, sourceURL: String) throws -> TVConfig {
        var raw = data
        // 去 BOM / 空白
        if let s = String(data: raw, encoding: .utf8) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") {
                // 可能是 base64 包装
                let cleaned = trimmed.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                if let decoded = Data(base64Encoded: cleaned), decoded.first == UInt8(ascii: "{") {
                    raw = decoded
                } else if let range = trimmed.range(of: "{"), let end = trimmed.range(of: "}", options: .backwards), range.lowerBound < end.upperBound {
                    raw = String(trimmed[range.lowerBound..<end.upperBound]).data(using: .utf8) ?? raw
                }
            }
        }
        let any = try? JSONSerialization.jsonObject(with: raw)
        let obj: [String: Any]
        if let dict = any as? [String: Any] {
            obj = dict
        } else if let arr = any as? [[String: Any]] {
            // 有些生态（XPTV 等）的接口只给一个站点数组，没有 spider/lives 外壳：
            // 按 CMS 采集站（type 1）收下，缺 key 的用名字补一个
            let sites = arr.enumerated().map { i, s -> [String: Any] in
                var m = s
                if m["key"] == nil {
                    let name = (m["name"] as? String) ?? "站\(i + 1)"
                    m["key"] = "s\(i)-" + name
                }
                if m["type"] == nil { m["type"] = 1 }
                return m
            }
            obj = ["sites": sites]
        } else {
            throw NSError(domain: "xtv", code: 1, userInfo: [NSLocalizedDescriptionKey: "配置不是有效的 JSON 对象"])
        }
        var cfg = TVConfig()
        cfg.sourceURL = sourceURL
        cfg.spider = (obj["spider"] as? String) ?? ""
        cfg.wallpaper = (obj["wallpaper"] as? String) ?? ""

        for s in (obj["sites"] as? [[String: Any]]) ?? [] {
            guard let key = s["key"] as? String, let api = s["api"] as? String else { continue }
            let type = (s["type"] as? Int) ?? Int((s["type"] as? String) ?? "3") ?? 3
            var extStr: String? = nil
            if let e = s["ext"] as? String { extStr = e }
            else if let e = s["ext"] { extStr = String(data: (try? JSONSerialization.data(withJSONObject: e)) ?? Data(), encoding: .utf8) }
            let flag: (String) -> Bool = { k in
                if let v = s[k] as? Int { return v != 0 }
                if let v = s[k] as? String { return v != "0" }
                return false
            }
            cfg.sites.append(Site(
                key: key,
                name: (s["name"] as? String) ?? key,
                type: type, api: api, ext: extStr,
                searchable: flag("searchable"), quickSearch: flag("quickSearch"),
                filterable: flag("filterable"),
                jar: s["jar"] as? String,
                playerType: (s["playerType"] as? Int) ?? 0
            ))
        }
        for l in (obj["lives"] as? [[String: Any]]) ?? [] {
            guard let url = l["url"] as? String else { continue }
            cfg.lives.append(LiveSource(name: (l["name"] as? String) ?? "直播", url: url, ua: l["ua"] as? String))
        }
        for p in (obj["parses"] as? [[String: Any]]) ?? [] {
            guard let url = p["url"] as? String else { continue }
            cfg.parses.append(ParseLine(name: (p["name"] as? String) ?? "解析", type: (p["type"] as? Int) ?? 0, url: url))
        }
        return cfg
    }
}

// MARK: - 通用视频模型（对齐 TVBox 返回格式）

struct Vod: Identifiable, Hashable {
    let id: String
    let name: String
    let pic: String
    let remarks: String
    let typeName: String
    var playFrom: [String] = []
    var playURLs: [[Episode]] = []   // 与 playFrom 对齐
    var content: String = ""
    var director: String = ""
    var actor: String = ""
    var year: String = ""
    var area: String = ""
}

struct Episode: Identifiable, Hashable {
    var id: String { name + url }
    let name: String
    let url: String
}

struct VodCategory: Identifiable, Hashable {
    let id: String
    let name: String
}

struct HomeResult {
    var categories: [VodCategory] = []
    var list: [Vod] = []
}

enum VodParser {
    /// 解析首页：兼容 TVBox 标准字段与加密源压缩键名
    static func parseList(_ obj: [String: Any]) -> HomeResult {
        var r = HomeResult()
        if let cls = obj["class"] as? [[String: Any]] {
            for c in cls {
                let id = anyToString(c["type_id"])
                let name = (c["type_name"] as? String) ?? id
                if !id.isEmpty { r.categories.append(VodCategory(id: id, name: name)) }
            }
        } else if let cls = obj["a"] as? [[String: Any]] {
            for c in cls {
                let id = anyToString(c["a"])
                let name = (c["b"] as? String) ?? id
                if !id.isEmpty { r.categories.append(VodCategory(id: id, name: name)) }
            }
        }
        r.list = vods(from: obj)
        return r
    }

    /// 从任意返回体取视频数组，兼容 list / 压缩键 b
    static func vods(from obj: [String: Any]) -> [Vod] {
        if let list = obj["list"] as? [[String: Any]], !list.isEmpty {
            return parseVods(list)
        }
        if let list = obj["b"] as? [[String: Any]],
           list.contains(where: { $0["c"] != nil }) {
            return parseCompactVods(list)
        }
        return parseVods(obj["list"] as? [[String: Any]] ?? [])
    }

    /// 加密源压缩格式：a=分类名 b=id c=片名 d=封面 e=备注 f=年份 g=地区 h=演员 i=导演 j=简介 k=线路 l=选集
    static func parseCompactVods(_ arr: [[String: Any]]) -> [Vod] {
        arr.compactMap { v in
            let id = anyToString(v["b"])
            let name = (v["c"] as? String) ?? ""
            guard !id.isEmpty, !name.isEmpty else { return nil }
            var vod = Vod(id: id, name: name,
                          pic: (v["d"] as? String) ?? "",
                          remarks: (v["e"] as? String) ?? "",
                          typeName: (v["a"] as? String) ?? "")
            vod.year = anyToString(v["f"])
            vod.area = (v["g"] as? String) ?? ""
            vod.actor = (v["h"] as? String) ?? ""
            vod.director = (v["i"] as? String) ?? ""
            vod.content = (v["j"] as? String) ?? ""
            if let from = v["k"] as? String, let urlStr = v["l"] as? String {
                attachPlay(&vod, from: from, urlStr: urlStr)
            }
            return vod
        }
    }

    static func attachPlay(_ vod: inout Vod, from: String, urlStr: String) {
        let sep = from.contains("$$$") ? "$$$" : ","
        let flags = from.components(separatedBy: sep)
        let groups = urlStr.components(separatedBy: sep)
        vod.playFrom = flags
        vod.playURLs = groups.map { g in
            g.components(separatedBy: "#").compactMap { seg in
                let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return nil }
                if let idx = t.firstIndex(of: "$") {
                    return Episode(name: String(t[t.startIndex..<idx]), url: String(t[t.index(after: idx)...]))
                }
                return Episode(name: "播放", url: t)
            }
        }
    }

    /// 解析 TVBox 标准返回 {list:[{vod_id, vod_name, vod_pic, vod_remarks, vod_play_from, vod_play_url...}]}
    static func parseVods(_ arr: [[String: Any]]) -> [Vod] {
        arr.compactMap { v in
            let id = anyToString(v["vod_id"])
            let name = (v["vod_name"] as? String) ?? ""
            guard !id.isEmpty, !name.isEmpty else { return nil }
            var vod = Vod(id: id, name: name,
                          pic: (v["vod_pic"] as? String) ?? "",
                          remarks: (v["vod_remarks"] as? String) ?? "",
                          typeName: (v["type_name"] as? String) ?? "")
            vod.content = (v["vod_content"] as? String) ?? ""
            vod.director = (v["vod_director"] as? String) ?? ""
            vod.actor = (v["vod_actor"] as? String) ?? ""
            vod.year = anyToString(v["vod_year"])
            vod.area = (v["vod_area"] as? String) ?? ""
            if let from = v["vod_play_from"] as? String, let urlStr = v["vod_play_url"] as? String {
                let sep = from.contains("$$$") ? "$$$" : ","
                let flags = from.components(separatedBy: sep)
                let groups = urlStr.components(separatedBy: sep)
                vod.playFrom = flags
                vod.playURLs = groups.map { g in
                    g.components(separatedBy: "#").compactMap { seg in
                        let t = seg.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !t.isEmpty else { return nil }
                        if let idx = t.firstIndex(of: "$") {
                            return Episode(name: String(t[t.startIndex..<idx]), url: String(t[t.index(after: idx)...]))
                        }
                        return Episode(name: "播放", url: t)
                    }
                }
            }
            return vod
        }
    }

    static func anyToString(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let i = v as? Int { return String(i) }
        if let d = v as? Double { return String(Int(d)) }
        return ""
    }
}