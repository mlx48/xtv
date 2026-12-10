import Foundation

struct DmItem: Identifiable {
    let id = UUID()
    let time: Double
    let mode: Int         // 1/2/3 滚动，4 底部，5 顶部
    let color: UInt32
    let text: String
}

enum DanmakuClient {
    static func fetch(base: String, name: String, episode: String) async throws -> [DmItem] {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty { throw TvBoxError.message("还没配弹幕接口（设置里填自己的 danmu_api 地址）") }
        let fileName = episode.isEmpty ? name : "\(name) \(episode)"
        var req = URLRequest(url: URL(string: b.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/v2/match")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["fileName": fileName])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (o["isMatched"] as? Bool) == true,
              let matches = o["matches"] as? [[String: Any]] else { return [] }
        let want = episodeNumber(episode)
        var eid = 0
        for m in matches {
            let n = episodeNumber((m["episodeTitle"] as? String) ?? "")
            if want == 0 || n == want {
                eid = (m["episodeId"] as? Int) ?? 0
                break
            }
        }
        if eid == 0 { return [] }
        let xml = String(data: try await TvBox.get(b + "/api/v2/comment/\(eid)?format=xml"), encoding: .utf8) ?? ""
        return parseXML(xml)
    }

    static func episodeNumber(_ s: String) -> Int {
        let digits = s.filter { $0.isNumber }
        guard let n = Int(digits), n <= 9999 else { return 0 }
        return n
    }

    static func parseXML(_ xml: String) -> [DmItem] {
        var out: [DmItem] = []
        let re = try! NSRegularExpression(pattern: "<d p=\"([^\"]+)\"[^>]*>([\\s\\S]*?)</d>")
        let ns = xml as NSString
        re.enumerateMatches(in: xml, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let p = ns.substring(with: m.range(at: 1)).components(separatedBy: ",")
            let text = decode(ns.substring(with: m.range(at: 2)))
            if text.isEmpty { return }
            out.append(DmItem(time: Double(p.first ?? "0") ?? 0,
                              mode: Int(p.count > 1 ? p[1] : "1") ?? 1,
                              color: UInt32(p.count > 3 ? p[3] : "16777215", radix: 16) ?? 0xFFFFFF,
                              text: text))
        }
        return out.sorted { $0.time < $1.time }
    }

    static func decode(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}