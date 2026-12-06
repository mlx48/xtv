import Foundation

enum Net {
    static let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    static func session(timeout: TimeInterval = 30) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.httpAdditionalHeaders = ["User-Agent": ua]
        return URLSession(configuration: c)
    }

    static func get(_ url: String, ua: String? = nil, timeout: TimeInterval = 30) async throws -> Data {
        guard let u = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw NSError(domain: "xtv", code: 2, userInfo: [NSLocalizedDescriptionKey: "无效链接: \(url)"])
        }
        var req = URLRequest(url: u)
        req.setValue(ua ?? self.ua, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await session(timeout: timeout).data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "xtv", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(url)"])
        }
        return data
    }

    static func getJSON(_ url: String, ua: String? = nil) async throws -> [String: Any] {
        let data = try await get(url, ua: ua)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "xtv", code: 3, userInfo: [NSLocalizedDescriptionKey: "返回不是 JSON"])
        }
        return obj
    }
}

// MARK: - 直播源解析（m3u + txt/DIYP）

enum LiveParser {
    static func parse(_ text: String) -> [LiveChannel] {
        if text.contains("#EXTM3U") || text.contains("#EXTINF") {
            return parseM3U(text)
        }
        return parseTXT(text)
    }

    static func parseM3U(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var pendingName = ""
        var pendingGroup = "未分组"
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#EXTINF") {
                if let comma = t.lastIndex(of: ",") {
                    pendingName = String(t[t.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
                }
                if let r = t.range(of: "group-title=\"") {
                    let rest = t[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") {
                        pendingGroup = String(rest[rest.startIndex..<end])
                    }
                }
            } else if !t.isEmpty && !t.hasPrefix("#") {
                let urls = t.components(separatedBy: "$$$").filter { $0.hasPrefix("http") || $0.hasPrefix("rtmp") || $0.hasPrefix("rtsp") }
                guard !urls.isEmpty else { continue }
                channels.append(LiveChannel(group: pendingGroup.isEmpty ? "未分组" : pendingGroup,
                                            name: pendingName.isEmpty ? "频道" : pendingName, urls: urls))
                pendingName = ""; pendingGroup = "未分组"
            }
        }
        return merge(channels)
    }

    static func parseTXT(_ text: String) -> [LiveChannel] {
        var channels: [LiveChannel] = []
        var group = "未分组"
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !t.hasPrefix("#") else { continue }
            if t.hasSuffix(",#genre#") {
                group = String(t.dropLast(8)).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let comma = t.firstIndex(of: ",") else { continue }
            let name = String(t[t.startIndex..<comma]).trimmingCharacters(in: .whitespaces)
            let urlPart = String(t[t.index(after: comma)...])
            let urls = urlPart.components(separatedBy: "#").filter { $0.contains("://") }
            guard !urls.isEmpty else { continue }
            channels.append(LiveChannel(group: group, name: name, urls: urls))
        }
        return merge(channels)
    }

    /// 同名同组频道合并多线路
    static func merge(_ channels: [LiveChannel]) -> [LiveChannel] {
        var order: [String] = []
        var map: [String: LiveChannel] = [:]
        for c in channels {
            let k = c.group + "|" + c.name
            if var exist = map[k] {
                exist = LiveChannel(group: exist.group, name: exist.name, urls: exist.urls + c.urls)
                map[k] = exist
            } else {
                map[k] = c
                order.append(k)
            }
        }
        return order.compactMap { map[$0] }
    }
}

// MARK: - type 0/1 采集站（MacCMS API）

struct MacCMSClient {
    let api: String

    func home() async throws -> HomeResult {
        let obj = try await Net.getJSON(api + "?ac=list")
        return VodParser.parseList(obj)
    }

    func category(tid: String, page: Int) async throws -> HomeResult {
        let obj = try await Net.getJSON(api + "?ac=detail&t=\(tid)&pg=\(page)")
        return VodParser.parseList(obj)
    }

    func detail(id: String) async throws -> [Vod] {
        let obj = try await Net.getJSON(api + "?ac=detail&ids=\(id)")
        return VodParser.parseVods(obj["list"] as? [[String: Any]] ?? [])
    }

    func search(_ keyword: String) async throws -> [Vod] {
        let wd = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let obj = try await Net.getJSON(api + "?ac=detail&wd=\(wd)")
        return VodParser.parseVods(obj["list"] as? [[String: Any]] ?? [])
    }
}

// MARK: - 解析线路（parses type 1: JSON 接口）

enum ParseResolver {
    static func resolve(pageURL: String, parses: [ParseLine]) async -> String? {
        for p in parses where p.type == 1 {
            do {
                let obj = try await Net.getJSON(p.url + pageURL, timeout: 20)
                if let url = obj["url"] as? String, url.hasPrefix("http") { return url }
            } catch { continue }
        }
        return nil
    }
}

extension Net {
    static func getJSON(_ url: String, ua: String? = nil, timeout: TimeInterval) async throws -> [String: Any] {
        let data = try await get(url, ua: ua, timeout: timeout)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "xtv", code: 3, userInfo: [NSLocalizedDescriptionKey: "返回不是 JSON"])
        }
        return obj
    }
}