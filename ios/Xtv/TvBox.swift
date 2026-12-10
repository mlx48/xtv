import Foundation

struct Site: Identifiable, Hashable {
    let key: String
    let name: String
    let type: Int
    let api: String
    let ext: String?
    let searchable: Bool
    let flag: Int
    var id: String { key }
    var isSpider: Bool { api.hasPrefix("csp_") }
}

struct ParseLine: Hashable {
    let name: String
    let type: Int
    let url: String
}

struct TVConfig {
    let source: String
    let spider: String
    let sites: [Site]
    let parses: [ParseLine]
}

struct Episode: Hashable, Identifiable {
    let name: String
    let url: String
    var id: String { name + "|" + url }
}

struct Vod: Identifiable, Hashable {
    let id: String
    let name: String
    let pic: String
    let remarks: String
    let typeName: String
    let content: String
    let year: String
    let area: String
    var playFrom: [String] = []
    var playUrls: [[Episode]] = []
}

struct HomeResult {
    let classes: [(id: String, name: String)]
    let list: [Vod]
    let page: Int
    let pageCount: Int
}

enum TvBoxError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// JSON 采集源协议（与 macOS / 安卓同一套字段，iOS 不能跑 Java 引擎所以只支持 JSON 源）
enum TvBox {
    static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static func get(_ url: String) async throws -> Data {
        guard let u = URL(string: url) else { throw TvBoxError.message("地址不合法：\(url)") }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 {
            throw TvBoxError.message("HTTP \(h.statusCode)")
        }
        return data
    }

    static func json(_ url: String) async throws -> [String: Any] {
        let data = try await get(url)
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TvBoxError.message("返回不是 JSON")
        }
        return o
    }

    static func config(_ url: String) async throws -> TVConfig {
        var text = String(data: try await get(url), encoding: .utf8) ?? ""
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.hasPrefix("{") && !text.hasPrefix("[") {
            let clean = text.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
            if let d = Data(base64Encoded: clean), let s = String(data: d, encoding: .utf8), s.hasPrefix("{") {
                text = s
            } else if let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b {
                text = String(text[a...b])
            }
        }
        guard let data = text.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TvBoxError.message("配置解析失败")
        }
        var sites: [Site] = []
        for m in (o["sites"] as? [[String: Any]]) ?? [] {
            let key = (m["key"] as? String) ?? ""
            let api = (m["api"] as? String) ?? ""
            if key.isEmpty || api.isEmpty { continue }
            var ext: String?
            if let e = m["ext"], !(e is NSNull) { ext = e as? String ?? String(describing: e) }
            sites.append(Site(key: key,
                              name: (m["name"] as? String) ?? key,
                              type: (m["type"] as? Int) ?? 3,
                              api: api,
                              ext: ext,
                              searchable: (m["searchable"] as? Bool) ?? false,
                              flag: (m["playUrl"] as? Int) ?? 0))
        }
        if sites.isEmpty { throw TvBoxError.message("配置里没有可用站点") }
        let parses = ((o["parses"] as? [[String: Any]]) ?? []).map {
            ParseLine(name: ($0["name"] as? String) ?? "", type: ($0["type"] as? Int) ?? 0, url: ($0["url"] as? String) ?? "")
        }
        return TVConfig(source: url, spider: (o["spider"] as? String) ?? "", sites: sites, parses: parses)
    }

    static func check(_ site: Site) throws {
        if site.isSpider { throw TvBoxError.message("iOS 版暂不支持 jar 加密源（\(site.api)）\n换 JSON 采集源即可") }
    }

    static func home(_ site: Site) async throws -> HomeResult {
        try check(site)
        let sep = site.api.contains("?") ? "&" : "?"
        return normalize(try await json(site.api + sep + "ac=list"))
    }

    static func category(_ site: Site, cat: String, page: Int) async throws -> HomeResult {
        try check(site)
        var c = URLComponents(string: site.api)
        var items = c?.queryItems ?? []
        items += [URLQueryItem(name: "ac", value: "detail"),
                  URLQueryItem(name: "t", value: cat),
                  URLQueryItem(name: "pg", value: String(page))]
        c?.queryItems = items
        guard let u = c?.string else { throw TvBoxError.message("分类地址拼不出来") }
        return normalize(try await json(u))
    }

    static func search(_ site: Site, wd: String) async throws -> [Vod] {
        try check(site)
        var c = URLComponents(string: site.api)
        var items = c?.queryItems ?? []
        items += [URLQueryItem(name: "ac", value: "detail"), URLQueryItem(name: "wd", value: wd)]
        c?.queryItems = items
        guard let u = c?.string else { throw TvBoxError.message("搜索地址拼不出来") }
        return vods(try await json(u))
    }

    static func detail(_ site: Site, id: String) async throws -> Vod? {
        try check(site)
        var c = URLComponents(string: site.api)
        var items = c?.queryItems ?? []
        items += [URLQueryItem(name: "ac", value: "detail"), URLQueryItem(name: "ids", value: id)]
        c?.queryItems = items
        guard let u = c?.string else { throw TvBoxError.message("详情地址拼不出来") }
        return vods(try await json(u)).first
    }

    static func playURL(_ cfg: TVConfig, _ site: Site, _ epUrl: String) async throws -> String {
        if site.flag != 1 { return epUrl }
        for p in cfg.parses where p.type == 1 && !p.url.isEmpty {
            if let o = try? await json(p.url + epUrl), let u = o["url"] as? String, u.hasPrefix("http") {
                return u
            }
        }
        throw TvBoxError.message("这条线路需要解析，配置里没有可用的解析接口")
    }

    private static func normalize(_ o: [String: Any]) -> HomeResult {
        var cls: [(id: String, name: String)] = []
        for m in (o["class"] as? [[String: Any]]) ?? [] {
            let id = (m["type_id"] as? String) ?? ""
            if !id.isEmpty { cls.append((id, (m["type_name"] as? String) ?? id)) }
        }
        return HomeResult(classes: cls, list: vods(o),
                          page: (o["page"] as? Int) ?? 1, pageCount: (o["pagecount"] as? Int) ?? 1)
    }

    private static func vods(_ o: [String: Any]) -> [Vod] {
        var out: [Vod] = []
        for m in (o["list"] as? [[String: Any]]) ?? [] {
            let id = (m["vod_id"] as? String) ?? (m["vod_id"].map { "\($0)" } ?? "")
            let name = (m["vod_name"] as? String) ?? ""
            if id.isEmpty || name.isEmpty { continue }
            var v = Vod(id: id, name: name,
                        pic: (m["vod_pic"] as? String) ?? "",
                        remarks: (m["vod_remarks"] as? String) ?? "",
                        typeName: (m["type_name"] as? String) ?? "",
                        content: clean((m["vod_content"] as? String) ?? ""),
                        year: (m["vod_year"] as? String) ?? "",
                        area: (m["vod_area"] as? String) ?? "")
            v = attach(v, (m["vod_play_from"] as? String) ?? "", (m["vod_play_url"] as? String) ?? "")
            out.append(v)
        }
        return out
    }

    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func attach(_ v: Vod, _ from: String, _ urls: String) -> Vod {
        if from.isEmpty || urls.isEmpty { return v }
        let sep = from.contains("$$$") ? "$$$" : ","
        var nv = v
        nv.playFrom = from.components(separatedBy: sep)
        nv.playUrls = urls.components(separatedBy: sep).map { group in
            group.components(separatedBy: "#").compactMap { seg in
                let t = seg.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { return nil }
                if let i = t.firstIndex(of: "$") {
                    return Episode(name: String(t[..<i]), url: String(t[t.index(after: i)...]))
                }
                return Episode(name: "播放", url: t)
            }
        }
        return nv
    }
}