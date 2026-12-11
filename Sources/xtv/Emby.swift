import Foundation
import SwiftUI
import Combine

// MARK: - 原生 Emby 客户端（走 Emby REST API，支持用户名密码 / API Key 两种登录）

struct EmbyServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String          // http(s)://host:port
    var username: String = ""
    var password: String = ""
    var apiKey: String = ""  // 可选：管理员在后台生成的 API Key
    var token: String = ""   // 登录后缓存的 AccessToken
    var userId: String = ""  // 登录后缓存的 UserId

    var base: String {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while u.hasSuffix("/") { u.removeLast() }
        return u
    }
}

final class EmbyStore: ObservableObject {
    static let shared = EmbyStore()
    @Published var servers: [EmbyServer] = []
    private let key = "xtv.embyServers"
    private init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let l = try? JSONDecoder().decode([EmbyServer].self, from: d) { servers = l }
    }
    func save() {
        if let d = try? JSONEncoder().encode(servers) { UserDefaults.standard.set(d, forKey: key) }
    }
    func add(_ s: EmbyServer) { servers.append(s); save() }
    func remove(_ s: EmbyServer) { servers.removeAll { $0.id == s.id }; save() }
    func update(_ s: EmbyServer) {
        if let i = servers.firstIndex(where: { $0.id == s.id }) { servers[i] = s; save() }
    }
}

struct EmbyItem: Identifiable, Hashable {
    let id: String
    let name: String
    let type: String         // Movie / Series / Season / Episode / CollectionFolder
    let year: String
    let overview: String
    let pic: String
    let seriesId: String?
    let remark: String
    var rating: Double = 0
    var progress: Double = 0        // 0…1，已看进度
    var played: Bool = false
    var runtime: Double = 0         // 秒
    var index: Int = 0
    var season: Int = 0
    var dateAdded: String = ""
    var genres: [String] = []
    var seriesName: String = ""
    var officialRating: String = ""     // 分级，如 PG-13 / 16+
    var studios: [String] = []          // 出品/片商
    var taglines: [String] = []
    var people: [EmbyPerson] = []

    var remainText: String {
        guard runtime > 0, progress > 0.01 else { return "" }
        let left = runtime * (1 - progress)
        if left <= 30 { return "" }
        let m = Int(left / 60)
        return m >= 60 ? "剩 \(m / 60) 小时 \(m % 60) 分" : "剩 \(m) 分钟"
    }

    var runtimeText: String {
        guard runtime > 0 else { return "" }
        let m = Int(runtime / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟"
    }
}

struct EmbyAudio: Identifiable, Hashable {
    let id: Int
    let codec: String
    let profile: String
    let channels: Int
    let lang: String
    let title: String
    let bitrate: Int
    var isDefault: Bool = false

    var channelText: String {
        switch channels {
        case 1: return "单声道"
        case 2: return "立体声"
        case 6: return "5.1"
        case 8: return "7.1"
        case 0: return ""
        default: return "\(channels) 声道"
        }
    }
    /// 「DTS-HD MA 5.1 · 中文 · 3.2 Mbps」
    var label: String {
        var p: [String] = []
        let c = codec.uppercased()
        let name = profile.isEmpty || profile.lowercased() == "lc" ? c : "\(c) \(profile)"
        if !name.isEmpty { p.append(name) }
        if !channelText.isEmpty { p.append(channelText) }
        if !lang.isEmpty { p.append(EmbyLang.name(lang)) }
        if bitrate > 0 { p.append("\(bitrate / 1000) kbps") }
        return p.joined(separator: " · ")
    }
}

struct EmbySub: Identifiable, Hashable {
    let id: Int
    let codec: String
    let lang: String
    let title: String
    var isDefault: Bool = false
    var isForced: Bool = false

    var label: String {
        let n = title.isEmpty ? EmbyLang.name(lang) : title
        var p = [n]
        if isForced { p.append("强制") }
        if !codec.isEmpty { p.append(codec.uppercased()) }
        return p.joined(separator: " · ")
    }
}

enum EmbyLang {
    static func name(_ code: String) -> String {
        switch code.lowercased() {
        case "chi", "zh", "zho", "zh-cn", "zh-hans", "chs": return "中文"
        case "cht", "zh-tw", "zh-hant": return "繁体中文"
        case "eng", "en": return "英语"
        case "jpn", "ja": return "日语"
        case "kor", "ko": return "韩语"
        case "fra", "fre", "fr": return "法语"
        case "deu", "ger", "de": return "德语"
        case "spa", "es": return "西班牙语"
        case "rus", "ru": return "俄语"
        case "und", "": return ""
        default: return code
        }
    }
}

struct EmbyVersion: Identifiable, Hashable {
    let id: String
    let name: String
    let container: String
    let size: Double        // 字节
    var height: Int
    let bitrate: Int
    var width: Int = 0
    var videoCodec: String = ""
    var videoProfile: String = ""
    var hdr: String = ""            // 杜比视界 / HDR10+ / HDR10 / HLG / ""
    var dvProfile: String = ""      // 杜比视界 profile，如 5 / 7.6 / 8.1
    var frameRate: Double = 0
    var audios: [EmbyAudio] = []
    var subs: [EmbySub] = []
    var path: String = ""

    var resText: String { height > 0 ? "\(height)p" : "" }
    var sizeText: String {
        guard size > 0 else { return "" }
        let gb = size / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", size / 1_048_576)
    }
    /// 「2160p · HEVC · HDR10 · 45 Mbps」
    var videoLine: String {
        var p: [String] = []
        if height > 0 { p.append("\(height)p") }
        else if width > 0 { p.append("\(width)×\(height)") }
        if !videoCodec.isEmpty { p.append(videoCodec.uppercased()) }
        if !videoProfile.isEmpty, videoProfile.lowercased() != "main 10", videoProfile.lowercased() != "main" {
            p.append(videoProfile)
        }
        if !hdr.isEmpty {
            p.append(hdr == "杜比视界" && !dvProfile.isEmpty ? "杜比视界 P\(dvProfile)" : hdr)
        }
        if frameRate > 0 { p.append(String(format: "%.3f fps", frameRate)) }
        if bitrate > 0 { p.append(bitrate >= 1_000_000 ? "\(bitrate / 1_000_000) Mbps" : "\(bitrate / 1000) kbps") }
        return p.joined(separator: " · ")
    }

    /// 「1080p · MKV · 12.3 GB」，缺什么省什么
    var label: String {
        var parts: [String] = []
        if !resText.isEmpty { parts.append(resText) }
        if !container.isEmpty { parts.append(container.uppercased()) }
        if !sizeText.isEmpty { parts.append(sizeText) } else if bitrate > 0 { parts.append("\(bitrate / 1000) Mbps") }
        return parts.isEmpty ? name : parts.joined(separator: " · ")
    }
}

struct EmbyPerson: Identifiable, Hashable {
    let id: String
    let name: String
    let role: String    // 角色名；非演员时是职务（导演/编剧）
    let kind: String    // Actor / Director / Writer …
    var pic: String = ""

    var roleText: String {
        if kind == "Actor" { return role.isEmpty ? "演员" : "饰 \(role)" }
        if kind == "Director" { return "导演" }
        if kind == "Writer" { return "编剧" }
        return role.isEmpty ? kind : role
    }
}

// 登录后得到的会话，所有请求带着它走
struct EmbySession {
    let base: String
    let token: String        // AccessToken 或 API Key，都放 X-Emby-Token 头
    let userId: String
}

// MARK: - 排序

enum EmbySort: String, CaseIterable, Identifiable {
    case dateCreated = "DateCreated"
    case datePlayed = "DatePlayed"
    case sortName = "SortName"
    case year = "ProductionYear"
    case rating = "CommunityRating"
    case random = "Random"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .dateCreated: return "最近添加"
        case .datePlayed: return "最近观看"
        case .sortName: return "名称"
        case .year: return "年份"
        case .rating: return "评分"
        case .random: return "随机"
        }
    }
    var icon: String {
        switch self {
        case .dateCreated: return "clock"
        case .datePlayed: return "play.circle"
        case .sortName: return "textformat"
        case .year: return "calendar"
        case .rating: return "star"
        case .random: return "shuffle"
        }
    }
}

enum EmbyClient {
    /// 认证：优先用缓存 token；否则 API Key；否则用户名密码登录换 token
    static func authenticate(_ s: EmbyServer) async throws -> EmbySession {
        let base = s.base

        // 1) 已缓存 token + userId，直接复用
        if !s.token.isEmpty && !s.userId.isEmpty {
            return EmbySession(base: base, token: s.token, userId: s.userId)
        }

        // 2) 填了 API Key：取第一个用户
        if !s.apiKey.isEmpty {
            let uid = try await firstUserId(base: base, token: s.apiKey)
            return EmbySession(base: base, token: s.apiKey, userId: uid)
        }

        // 3) 用户名密码登录
        guard !s.username.isEmpty, !s.password.isEmpty else {
            throw NSError(domain: "emby", code: 3, userInfo: [NSLocalizedDescriptionKey: "请填用户名和密码，或填 API Key"])
        }
        return try await login(base: base, username: s.username, password: s.password)
    }

    /// POST /emby/Users/AuthenticateByName → AccessToken + UserId
    static func login(base: String, username: String, password: String) async throws -> EmbySession {
        guard let u = URL(string: "\(base)/emby/Users/AuthenticateByName") else {
            throw NSError(domain: "emby", code: 1, userInfo: [NSLocalizedDescriptionKey: "地址无效"])
        }
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(authHeader(), forHTTPHeaderField: "X-Emby-Authorization")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let (data, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode == 401 {
            throw NSError(domain: "emby", code: 401, userInfo: [NSLocalizedDescriptionKey: "用户名或密码不对（401）"])
        }
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let user = j["User"] as? [String: Any], let uid = user["Id"] as? String,
              let token = j["AccessToken"] as? String else {
            throw NSError(domain: "emby", code: 4, userInfo: [NSLocalizedDescriptionKey: "登录响应不完整"])
        }
        return EmbySession(base: base, token: token, userId: uid)
    }

    /// API Key 模式下取第一个用户 id
    static func firstUserId(base: String, token: String) async throws -> String {
        guard let u = URL(string: "\(base)/emby/Users") else {
            throw NSError(domain: "emby", code: 1, userInfo: [NSLocalizedDescriptionKey: "地址无效"])
        }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        r.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        let (data, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode == 401 {
            throw NSError(domain: "emby", code: 401, userInfo: [NSLocalizedDescriptionKey: "API Key 无效（401）"])
        }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
           let first = arr.first, let id = first["Id"] as? String { return id }
        throw NSError(domain: "emby", code: 2, userInfo: [NSLocalizedDescriptionKey: "API Key 模式拿不到用户，试试用用户名密码登录"])
    }

    static func authHeader() -> String {
        "MediaBrowser Client=\"xtv\", Device=\"Mac\", DeviceId=\"xtv-mac\", Version=\"1.0\""
    }

    static let fields = "Overview,ProductionYear,CommunityRating,UserData,RunTimeTicks,DateCreated,Genres,OfficialRating,ChildCount,RecursiveItemCount,ImageTags,ParentIndexNumber,IndexNumber,SeriesId,PrimaryImageAspectRatio,People,Studios,Taglines,PremiereDate,Path"

    static func esc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    /// 通用请求：认证统一走 X-Emby-Token 头
    static func req(_ url: String, session: EmbySession, method: String = "GET", body: Data? = nil) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw NSError(domain: "emby", code: 1, userInfo: [NSLocalizedDescriptionKey: "地址无效"]) }
        var r = URLRequest(url: u); r.httpMethod = method; r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(session.token, forHTTPHeaderField: "X-Emby-Token")
        if let b = body { r.httpBody = b; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: r)
        if let h = resp as? HTTPURLResponse {
            if h.statusCode == 401 { throw NSError(domain: "emby", code: 401, userInfo: [NSLocalizedDescriptionKey: "登录已过期，请到设置里重新登录"]) }
            if !(200...299).contains(h.statusCode) {
                throw NSError(domain: "emby", code: h.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(h.statusCode)"])
            }
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// 列表查询：筛选 + 排序 + 分页
    static func query(_ ses: EmbySession,
                      parentId: String?,
                      types: String,
                      search: String? = nil,
                      sort: EmbySort = .dateCreated,
                      ascending: Bool = false,
                      genres: [String] = [],
                      years: [String] = [],
                      ratings: [String] = [],
                      unplayed: Bool = false,
                      limit: Int = 200,
                      start: Int = 0) async throws -> (items: [EmbyItem], total: Int) {
        var url = "\(ses.base)/emby/Users/\(ses.userId)/Items?Recursive=true&Fields=\(fields)&ImageTypeLimit=1&EnableImageTypes=Primary&Limit=\(limit)&StartIndex=\(start)"
        if let p = parentId, !p.isEmpty { url += "&ParentId=\(p)" }
        if !types.isEmpty { url += "&IncludeItemTypes=\(types)" }
        if let q = search?.trimmingCharacters(in: .whitespaces), !q.isEmpty { url += "&SearchTerm=\(esc(q))" }
        url += "&SortBy=\(sort.rawValue)&SortOrder=\(ascending ? "Ascending" : "Descending")"
        if !genres.isEmpty { url += "&Genres=\(genres.map(esc).joined(separator: "%7C"))" }
        if !years.isEmpty { url += "&Years=\(years.joined(separator: ","))" }
        if !ratings.isEmpty { url += "&OfficialRatings=\(ratings.map(esc).joined(separator: "%7C"))" }
        if unplayed { url += "&Filters=IsUnplayed" }
        let j = try await req(url, session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return (arr.map { map($0, ses) }, j["TotalRecordCount"] as? Int ?? arr.count)
    }

    /// 继续观看（含剧集单集进度）
    static func resume(_ ses: EmbySession, limit: Int = 20) async throws -> [EmbyItem] {
        let url = "\(ses.base)/emby/Users/\(ses.userId)/Items/Resume?MediaTypes=Video&Limit=\(limit)&Fields=\(fields)&ImageTypeLimit=1&EnableImageTypes=Primary"
        let j = try await req(url, session: ses)
        return (j["Items"] as? [[String: Any]] ?? []).map { map($0, ses) }
    }

    /// 最近添加（该接口直接返回数组，不是 {Items:[]}）
    static func latest(_ ses: EmbySession, parentId: String? = nil, limit: Int = 24) async throws -> [EmbyItem] {
        var url = "\(ses.base)/emby/Users/\(ses.userId)/Items/Latest?Limit=\(limit)&Fields=\(fields)&ImageTypeLimit=1&EnableImageTypes=Primary"
        if let p = parentId, !p.isEmpty { url += "&ParentId=\(p)" }
        guard let u = URL(string: url) else { return [] }
        var r = URLRequest(url: u); r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(ses.token, forHTTPHeaderField: "X-Emby-Token")
        let (data, _) = try await URLSession.shared.data(for: r)
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            return arr.map { map($0, ses) }
        }
        if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = j["Items"] as? [[String: Any]] {
            return arr.map { map($0, ses) }
        }
        return []
    }

    static func views(_ ses: EmbySession) async throws -> [EmbyItem] {
        let j = try await req("\(ses.base)/emby/Users/\(ses.userId)/Views", session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return arr.map { map($0, ses) }.filter { $0.type != "Playlists" && $0.type != "Music" }
    }

    static func episodes(_ ses: EmbySession, seriesId: String) async throws -> [EmbyItem] {
        let url = "\(ses.base)/emby/Shows/\(seriesId)/Episodes?UserId=\(ses.userId)&Fields=\(fields)&ImageTypeLimit=1&EnableImageTypes=Primary"
        let j = try await req(url, session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return arr.map { map($0, ses) }
    }

    /// 可选筛选项（类型 / 年份 / 分级）
    /// 注意：部分第三方 Emby 服务端没有 /Items/Filters，退回 /Genres 与 /Years
    static func facets(_ ses: EmbySession, parentId: String?, types: String) async throws -> (genres: [String], years: [String], ratings: [String]) {
        var base = "\(ses.base)/emby/Genres?UserId=\(ses.userId)&Recursive=true"
        if let p = parentId, !p.isEmpty { base += "&ParentId=\(p)" }
        if !types.isEmpty { base += "&IncludeItemTypes=\(types)" }
        var genres: [String] = []
        if let j = try? await req(base, session: ses), let arr = j["Items"] as? [[String: Any]] {
            genres = arr.compactMap { $0["Name"] as? String }
        }

        var years: [String] = []
        var yurl = "\(ses.base)/emby/Years?UserId=\(ses.userId)&Recursive=true"
        if let p = parentId, !p.isEmpty { yurl += "&ParentId=\(p)" }
        if !types.isEmpty { yurl += "&IncludeItemTypes=\(types)" }
        if let j = try? await req(yurl, session: ses), let arr = j["Items"] as? [[String: Any]] {
            years = arr.compactMap { ($0["Name"] as? String) ?? ($0["Id"] as? String) }
                .filter { s in
                    guard let n = Int(s) else { return false }
                    return n >= 1900
                }
                .sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }
        }

        var ratings: [String] = []
        var furl = "\(ses.base)/emby/Items/Filters?UserId=\(ses.userId)"
        if let p = parentId, !p.isEmpty { furl += "&ParentId=\(p)" }
        if !types.isEmpty { furl += "&IncludeItemTypes=\(types)" }
        if let j = try? await req(furl, session: ses) {
            ratings = j["OfficialRatings"] as? [String] ?? []
        }
        return (genres, years, ratings)
    }

    /// 多版本：PlaybackInfo 里的 MediaSources
    static func versions(_ ses: EmbySession, itemId: String) async -> [EmbyVersion] {
        let body = try? JSONSerialization.data(withJSONObject: ["DeviceProfile": ["MaxStreamingBitrate": 40000000]])
        guard let j = try? await req("\(ses.base)/emby/Items/\(itemId)/PlaybackInfo?UserId=\(ses.userId)", session: ses, method: "POST", body: body),
              let srcs = j["MediaSources"] as? [[String: Any]] else { return [] }
        return srcs.enumerated().map { i, d in
            var v = EmbyVersion(id: d["Id"] as? String ?? "",
                                name: d["Name"] as? String ?? "版本 \(i + 1)",
                                container: d["Container"] as? String ?? "",
                                size: (d["Size"] as? NSNumber)?.doubleValue ?? 0,
                                height: (d["Height"] as? NSNumber)?.intValue ?? 0,
                                bitrate: (d["Bitrate"] as? NSNumber)?.intValue ?? 0)
            v.width = (d["Width"] as? NSNumber)?.intValue ?? 0
            v.path = d["Path"] as? String ?? ""

            let streams = d["MediaStreams"] as? [[String: Any]] ?? []
            for st in streams {
                let type = (st["Type"] as? String ?? "").lowercased()
                let idx = (st["Index"] as? NSNumber)?.intValue ?? 0
                if type == "video" {
                    if v.height == 0 { v.height = (st["Height"] as? NSNumber)?.intValue ?? 0 }
                    if v.width == 0 { v.width = (st["Width"] as? NSNumber)?.intValue ?? 0 }
                    v.videoCodec = st["Codec"] as? String ?? ""
                    v.videoProfile = st["Profile"] as? String ?? ""
                    v.hdr = hdrText(st)
                    v.dvProfile = dvProfileText(st)
                    if let fr = (st["RealFrameRate"] as? NSNumber)?.doubleValue ?? (st["FrameRate"] as? NSNumber)?.doubleValue {
                        v.frameRate = fr
                    }
                } else if type == "audio" {
                    v.audios.append(EmbyAudio(id: idx,
                                              codec: st["Codec"] as? String ?? "",
                                              profile: st["Profile"] as? String ?? "",
                                              channels: (st["Channels"] as? NSNumber)?.intValue ?? 0,
                                              lang: st["Language"] as? String ?? "",
                                              title: st["Title"] as? String ?? st["DisplayTitle"] as? String ?? "",
                                              bitrate: (st["BitRate"] as? NSNumber)?.intValue ?? 0,
                                              isDefault: st["IsDefault"] as? Bool ?? false))
                } else if type == "subtitle" {
                    v.subs.append(EmbySub(id: idx,
                                          codec: st["Codec"] as? String ?? "",
                                          lang: st["Language"] as? String ?? "",
                                          title: st["Title"] as? String ?? "",
                                          isDefault: st["IsDefault"] as? Bool ?? false,
                                          isForced: st["IsForced"] as? Bool ?? false))
                }
            }
            return v
        }
    }

    /// 动态范围：VideoRangeType / VideoRange / ExtendedVideoType 三处都认（不同服务端版本给的不一样）
    static func hdrText(_ st: [String: Any]) -> String {
        let t = (st["VideoRangeType"] as? String ?? "").uppercased()
        let r = (st["VideoRange"] as? String ?? "").uppercased()
        let e = (st["ExtendedVideoType"] as? String ?? "").uppercased()
        if t.contains("DOLBYVISION") || t.contains("DOVI") || r.contains("DOLBYVISION") || r.contains("DOVI") || e.contains("DOLBYVISION") {
            return "杜比视界"
        }
        if t.contains("HDR10PLUS") || t.contains("HDR10+") { return "HDR10+" }
        if t.contains("HDR10") || r.contains("HDR10") { return "HDR10" }
        if t.contains("HLG") || r.contains("HLG") { return "HLG" }
        if r == "HDR" { return "HDR" }
        return ""
    }

    /// 杜比视界 profile：优先 ExtendedVideoSubType（DoviProfile5 / DoviProfile76）、
    /// 再退回 ExtendedVideoSubTypeDescription（「Profile 7.6 (Bluray)」），
    /// 都没有就按 VideoRangeType 的兼容层猜：DOVI=5、DOVIWithHDR10=8.1、DOVIWithHLG=8.4
    static func dvProfileText(_ st: [String: Any]) -> String {
        let desc = st["ExtendedVideoSubTypeDescription"] as? String ?? ""
        if let r = desc.range(of: "Profile ") {
            let tail = desc[r.upperBound...]
            let num = tail.prefix { $0.isNumber || $0 == "." }
            if !num.isEmpty { return String(num) }
        }
        let sub = (st["ExtendedVideoSubType"] as? String ?? "").uppercased()
        if sub.contains("DOVIPROFILE") {
            let raw = sub.replacingOccurrences(of: "DOVIPROFILE", with: "")
                .filter { $0.isNumber }
            // Emby 把 7.6 / 8.1 / 8.4 打包成 76 / 81 / 84
            switch raw {
            case "76": return "7.6"
            case "81": return "8.1"
            case "84": return "8.4"
            default: if !raw.isEmpty { return raw }
            }
        }
        let t = (st["VideoRangeType"] as? String ?? "").uppercased()
        if t.contains("DOVIWITHHDR10") { return "8.1" }
        if t.contains("DOVIWITHHLG") { return "8.4" }
        if t.contains("DOLBYVISION") || t.contains("DOVI") { return "5" }
        let r = (st["VideoRange"] as? String ?? "").uppercased()
        if r.contains("DOLBYVISION") || r.contains("DOVI") { return "5" }
        return ""
    }

    /// 单片完整信息（People / Studios / Taglines 只有详情接口给得全）
    static func itemDetail(_ ses: EmbySession, itemId: String) async -> EmbyItem? {
        let url = "\(ses.base)/emby/Items/\(itemId)?UserId=\(ses.userId)&Fields=\(fields)"
        guard let j = try? await req(url, session: ses) else { return nil }
        return map(j, ses)
    }

    static func playURL(_ ses: EmbySession, itemId: String, mediaSourceId: String? = nil) async throws -> String {
        let body = try? JSONSerialization.data(withJSONObject: ["DeviceProfile": ["MaxStreamingBitrate": 40000000]])
        let j = try await req("\(ses.base)/emby/Items/\(itemId)/PlaybackInfo?UserId=\(ses.userId)", session: ses, method: "POST", body: body)
        if let sources = j["MediaSources"] as? [[String: Any]] {
            let first = mediaSourceId.flatMap { mid in sources.first { ($0["Id"] as? String) == mid } } ?? sources.first ?? [:]
            if !first.isEmpty {
                if let d = first["DirectStreamUrl"] as? String, !d.isEmpty {
                    return ses.base + (d.hasPrefix("/") ? d : "/" + d)
                }
                if let t = first["TranscodingUrl"] as? String, !t.isEmpty {
                    return ses.base + (t.hasPrefix("/") ? t : "/" + t)
                }
            }
        }
        return "\(ses.base)/emby/Videos/\(itemId)/stream?static=true&api_key=\(ses.token)"
    }

    // MARK: 已看标记

    static func markPlayed(_ ses: EmbySession, itemId: String, played: Bool) async {
        let method = played ? "POST" : "DELETE"
        _ = try? await req("\(ses.base)/emby/Users/\(ses.userId)/PlayedItems/\(itemId)", session: ses, method: method)
    }

    // MARK: 播放进度上报

    enum ReportKind: String {
        case start = "Playing"
        case progress = "Playing/Progress"
        case stop = "Playing/Stopped"
    }

    static func report(_ ses: EmbySession, itemId: String, position: Double, kind: ReportKind) async {
        let ticks = Int64(max(0, position) * 10_000_000)
        var body: [String: Any] = [
            "ItemId": itemId,
            "PositionTicks": ticks,
            "CanSeek": true,
            "PlayMethod": "DirectStream",
            "PlaySessionId": "xtv-\(ProcessInfo.processInfo.processIdentifier)"
        ]
        if kind == .progress || kind == .stop { body["IsPaused"] = false }
        guard let d = try? JSONSerialization.data(withJSONObject: body) else { return }
        _ = try? await req("\(ses.base)/emby/Sessions/\(kind.rawValue)", session: ses, method: "POST", body: d)
    }

    static func map(_ d: [String: Any], _ ses: EmbySession) -> EmbyItem {
        let id = d["Id"] as? String ?? ""
        let type = d["Type"] as? String ?? ""
        let year = (d["ProductionYear"] as? Int).map(String.init) ?? ""
        let ud = d["UserData"] as? [String: Any] ?? [:]
        let posTicks = (ud["PlaybackPositionTicks"] as? NSNumber)?.doubleValue ?? 0
        let played = ud["Played"] as? Bool ?? false
        let runtimeTicks = (d["RunTimeTicks"] as? NSNumber)?.doubleValue ?? 0
        let runtime = runtimeTicks / 10_000_000
        var progress: Double = 0
        if !played, runtimeTicks > 0, posTicks > 0 { progress = min(1, posTicks / runtimeTicks) }

        let seriesId = d["SeriesId"] as? String
        let hasPrimary = ((d["ImageTags"] as? [String: Any])?["Primary"]) != nil
        // 剧集本身常常没有封面，退回到剧的海报
        var picId = id
        if type == "Episode", !hasPrimary, let sid = seriesId, !sid.isEmpty { picId = sid }

        let index = d["IndexNumber"] as? Int ?? 0
        let season = d["ParentIndexNumber"] as? Int ?? 0
        var remark = year
        switch type {
        case "Episode":
            remark = season > 0 ? "S\(season)E\(index)" : "第\(index)集"
        case "Series":
            if let sc = d["RecursiveItemCount"] as? Int, sc > 0 { remark = "\(sc) 集" }
            else if let sc = d["ChildCount"] as? Int, sc > 0 { remark = "\(sc) 集" }
        case "Season":
            if let sc = d["ChildCount"] as? Int, sc > 0 { remark = "\(sc) 集" }
        default:
            break
        }

        return EmbyItem(
            id: id,
            name: d["Name"] as? String ?? "",
            type: type,
            year: year,
            overview: d["Overview"] as? String ?? "",
            pic: "\(ses.base)/emby/Items/\(picId)/Images/Primary?maxHeight=480&quality=90&api_key=\(ses.token)",
            seriesId: seriesId,
            remark: remark,
            rating: (d["CommunityRating"] as? NSNumber)?.doubleValue ?? 0,
            progress: progress,
            played: played,
            runtime: runtime,
            index: index,
            season: season,
            dateAdded: d["DateCreated"] as? String ?? "",
            genres: d["Genres"] as? [String] ?? [],
            seriesName: d["SeriesName"] as? String ?? "",
            officialRating: d["OfficialRating"] as? String ?? "",
            studios: (d["Studios"] as? [[String: Any]] ?? []).compactMap { $0["Name"] as? String },
            taglines: d["Taglines"] as? [String] ?? [],
            people: (d["People"] as? [[String: Any]] ?? []).compactMap { p in
                guard let pid = p["Id"] as? String, let pn = p["Name"] as? String else { return nil }
                return EmbyPerson(id: pid, name: pn,
                                  role: p["Role"] as? String ?? "",
                                  kind: p["Type"] as? String ?? "",
                                  pic: "\(ses.base)/emby/Items/\(pid)/Images/Primary?maxHeight=200&quality=90&api_key=\(ses.token)")
            })
    }
}

// MARK: - 播放进度上报器（每 10 秒一次，关窗即结算）

@MainActor
final class EmbyPlayback {
    static let shared = EmbyPlayback()
    private var ses: EmbySession?
    private var itemId = ""
    private var timer: Timer?
    private var lastReport = Date.distantPast
    private var lastPos: Double = 0
    private var startPos: Double = 0

    var activeItemId: String { itemId }

    func begin(_ s: EmbySession, itemId: String, startAt: Double) {
        end()
        self.ses = s
        self.itemId = itemId
        self.startPos = startAt
        self.lastPos = startAt
        self.lastReport = Date()
        Task { await EmbyClient.report(s, itemId: itemId, position: startAt, kind: .start) }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            Task { @MainActor in EmbyPlayback.shared.tick() }
        }
    }

    func tick() {
        guard let s = ses, !itemId.isEmpty else { return }
        if !PlayerWindow.shared.isOpen { end(); return }
        let pos = PlayerWindow.shared.positionSeconds()
        if pos > 0 { lastPos = pos }
        guard Date().timeIntervalSince(lastReport) >= 10 else { return }
        lastReport = Date()
        let p = lastPos
        Task { await EmbyClient.report(s, itemId: itemId, position: p, kind: .progress) }
    }

    func end() {
        timer?.invalidate()
        timer = nil
        guard let s = ses, !itemId.isEmpty else { itemId = ""; ses = nil; return }
        let p = max(lastPos, startPos)
        let iid = itemId
        itemId = ""
        ses = nil
        Task { await EmbyClient.report(s, itemId: iid, position: p, kind: .stop) }
    }
}

// MARK: - 浏览状态

@MainActor
final class EmbyVM: ObservableObject {
    @Published var ses: EmbySession?
    @Published var loading = false
    @Published var error: String?
    @Published var views: [EmbyItem] = []
    @Published var resume: [EmbyItem] = []
    @Published var latest: [EmbyItem] = []
    @Published var lib: EmbyItem?
    @Published var items: [EmbyItem] = []
    @Published var total = 0
    @Published var series: EmbyItem?
    @Published var eps: [EmbyItem] = []

    // 筛选 / 排序
    @Published var sort: EmbySort = .dateCreated
    @Published var ascending = false
    @Published var kind: String = "all"            // all / movie / series
    @Published var unplayed = false
    @Published var genres: [String] = []
    @Published var years: [String] = []
    @Published var ratings: [String] = []
    @Published var facetGenres: [String] = []
    @Published var facetYears: [String] = []
    @Published var facetRatings: [String] = []

    var server: EmbyServer

    init(server: EmbyServer) { self.server = server }

    var hasFilter: Bool { !genres.isEmpty || !years.isEmpty || !ratings.isEmpty || unplayed }

    var types: String {
        switch kind {
        case "movie": return "Movie"
        case "series": return "Series"
        default: return "Movie,Series"
        }
    }

    var sesSession: EmbySession {
        ses ?? EmbySession(base: server.base, token: server.token, userId: server.userId)
    }

    func load() async {
        loading = true; error = nil
        do {
            let s = try await EmbyClient.authenticate(server)
            ses = s
            var sv = server
            sv.token = s.token; sv.userId = s.userId
            EmbyStore.shared.update(sv)
            server = sv
            views = try await EmbyClient.views(s)
            if views.isEmpty { error = "这个账号看不到任何媒体库" }
            resume = (try? await EmbyClient.resume(s)) ?? []
            latest = (try? await EmbyClient.latest(s)) ?? []
        } catch {
            self.error = "连接失败：\(error.localizedDescription)"
            LogStore.shared.error("Emby", server.name, self.error ?? "")
        }
        loading = false
    }

    func openLibrary(_ l: EmbyItem) async {
        lib = l; series = nil; eps = []
        genres = []; years = []; ratings = []; unplayed = false
        items = []; total = 0
        let f = try? await EmbyClient.facets(sesSession, parentId: l.id, types: "Movie,Series")
        facetGenres = f?.genres ?? []
        facetYears = f?.years ?? []
        facetRatings = f?.ratings ?? []
        await reload()
    }

    func reload() async {
        guard lib != nil, ses != nil else { return }
        loading = true; error = nil
        do {
            let r = try await EmbyClient.query(sesSession,
                                               parentId: lib?.id,
                                               types: types,
                                               sort: sort,
                                               ascending: ascending,
                                               genres: genres,
                                               years: years,
                                               ratings: ratings,
                                               unplayed: unplayed)
            items = r.items; total = r.total
        } catch {
            self.error = error.localizedDescription
            LogStore.shared.error("Emby", server.name, self.error ?? "")
        }
        loading = false
    }

    func loadMore() async {
        guard lib != nil, ses != nil, items.count < total else { return }
        let r = try? await EmbyClient.query(sesSession, parentId: lib?.id, types: types, sort: sort,
                                            ascending: ascending, genres: genres, years: years,
                                            ratings: ratings, unplayed: unplayed, limit: 200, start: items.count)
        if let r = r {
            let old = Set(items.map { $0.id })
            items += r.items.filter { !old.contains($0.id) }
            total = r.total
        }
    }

    func searchGlobal(_ q: String) async -> [EmbyItem] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        // 搜索是全局的：不带 ParentId，避免在某个媒体库内搜索时结果被限定成 0 条
        let r = try? await EmbyClient.query(sesSession, parentId: nil, types: "Movie,Series", search: t)
        return r?.items ?? []
    }

    func openSeries(_ it: EmbyItem) async {
        series = it
        loading = true
        eps = (try? await EmbyClient.episodes(sesSession, seriesId: it.id)) ?? []
        loading = false
    }

    func back() {
        if series != nil { series = nil; eps = [] }
        else if lib != nil { lib = nil; items = [] }
    }

    func play(_ it: EmbyItem, header: String, mediaSourceId: String? = nil) {
        let s = sesSession
        let seriesName = series?.name
        Task {
            // 剧集：把整季都拉下来，选集面板才有东西可选
            var list: [EmbyItem] = []
            if it.type == "Episode", let sid = it.seriesId, !sid.isEmpty {
                if let se = series, se.id == sid, !eps.isEmpty {
                    list = eps
                } else {
                    list = (try? await EmbyClient.episodes(s, seriesId: sid)) ?? []
                    if list.isEmpty { list = [it] }
                }
            } else {
                list = [it]
            }
            let cur = list.firstIndex(where: { $0.id == it.id }) ?? 0
            await playAt(list: list, index: cur, header: header, seriesName: seriesName, mediaSourceId: mediaSourceId)
        }
    }

    /// 播某一集，并把整季写进播放会话——播放器里的「选集」面板据此换片
    private func playAt(list: [EmbyItem], index: Int, header: String, seriesName: String?, mediaSourceId: String? = nil) async {
        guard index >= 0, index < list.count else { return }
        let s = sesSession
        let it = list[index]
        do {
            let url = try await EmbyClient.playURL(s, itemId: it.id, mediaSourceId: mediaSourceId)
            let start = it.progress * it.runtime
            let resumeAt = start > 20 ? max(0, start - 3) : 0
            PlayerWindow.shared.play(url: url, title: "\(header) · \(it.name)", headers: [:], engine: .mpv, startAt: resumeAt)
            var dmName = it.name
            if it.type == "Episode" {
                let se = seriesName ?? it.seriesName
                if !se.isEmpty { dmName = "\(se) \(it.name)" }
            }
            PlayerWindow.shared.loadDanmaku(vodName: dmName, episode: it.name)
            EmbyPlayback.shared.begin(s, itemId: it.id, startAt: resumeAt)

            if list.count > 1 {
                let playName = seriesName ?? (list.first?.seriesName.isEmpty == false ? list[0].seriesName : it.name)
                let vod = Vod(id: it.seriesId ?? it.id, name: playName, pic: it.pic,
                              remarks: "", typeName: "Emby")
                let mapped = list.map { x in
                    Episode(name: x.index > 0 ? "第\(x.index)集 \(x.name)" : x.name, url: x.id)
                }
                PlaybackSession.shared.start(vod: vod, flag: "Emby", episodes: mapped, index: index)
                PlaybackSession.shared.switchHandler = { [weak self] i in
                    guard let self else { return }
                    Task { await self.playAt(list: list, index: i, header: header, seriesName: seriesName) }
                }
            } else {
                PlaybackSession.shared.clear()
            }
        } catch {
            LogStore.shared.error("播放", header, "Emby \(it.name): \(error.localizedDescription)")
        }
    }

    func togglePlayed(_ it: EmbyItem) {
        Task {
            await EmbyClient.markPlayed(sesSession, itemId: it.id, played: !it.played)
            if let s = series { await openSeries(s) } else { await reload() }
            resume = (try? await EmbyClient.resume(sesSession)) ?? resume
        }
    }
}

// MARK: - Emby 浏览视图（参照 SenPlayer：继续观看 / 海报墙 / 筛选 / 排序）

struct EmbyView: View {
    @EnvironmentObject var store: AppStore
    let server: EmbyServer
    @StateObject private var vm: EmbyVM
    @State private var query = ""
    @State private var results: [EmbyItem] = []
    @State private var showFilter = false
    @State private var detail: EmbyItem?

    init(server: EmbyServer) {
        self.server = server
        _vm = StateObject(wrappedValue: EmbyVM(server: server))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if vm.loading && vm.items.isEmpty && vm.views.isEmpty {
                Spacer(); ProgressView().frame(maxWidth: .infinity); Spacer()
            } else if let e = vm.error, vm.views.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(e).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重试") { Task { await vm.load() } }
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !query.isEmpty { searchResults }
                        else if vm.series != nil { seriesBody }
                        else if vm.lib != nil { libraryBody }
                        else { homeBody }
                    }
                    .padding(18)
                }
            }
        }
        .task { if vm.views.isEmpty, vm.error == nil { await vm.load() } }
        .sheet(isPresented: $showFilter) {
            EmbyFilterSheet(vm: vm) { Task { await vm.reload() } }
        }
        .sheet(item: $detail) { it in
            EmbyDetailSheet(vm: vm, server: server, item: it)
        }
    }

    // MARK: 顶栏

    private var header: some View {
        HStack(spacing: 10) {
            if vm.lib != nil || vm.series != nil {
                Button { vm.back() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(titleText).font(.title3.bold())
                if vm.lib != nil, vm.series == nil, vm.total > 0 {
                    Text("\(vm.total) 部").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if vm.lib != nil && vm.series == nil {
                Picker("", selection: Binding(get: { vm.kind }, set: { v in
                    vm.kind = v
                    Task { await vm.reload() }
                })) {
                    Text("全部").tag("all")
                    Text("电影").tag("movie")
                    Text("剧集").tag("series")
                }
                .pickerStyle(.segmented).frame(width: 190).labelsHidden()

                Menu {
                    ForEach(EmbySort.allCases) { s in
                        Button {
                            if vm.sort == s { vm.ascending.toggle() } else { vm.sort = s; vm.ascending = (s == .sortName) }
                            Task { await vm.reload() }
                        } label: {
                            Label(s.label + (vm.sort == s ? (vm.ascending ? " ↑" : " ↓") : ""), systemImage: s.icon)
                        }
                    }
                } label: {
                    Label("排序", systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton).frame(width: 84)

                Button {
                    showFilter = true
                } label: {
                    Label(vm.hasFilter ? "筛选·\(vm.genres.count + vm.years.count + vm.ratings.count + (vm.unplayed ? 1 : 0))" : "筛选",
                          systemImage: "line.3.horizontal.decrease.circle")
                }
                .buttonStyle(.borderless)
            }

            TextField("搜索…", text: $query)
                .textFieldStyle(.roundedBorder).frame(width: 170)
                .onSubmit { Task { results = await vm.searchGlobal(query) } }
            if vm.lib == nil && vm.series == nil {
                Button { Task { await vm.load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("刷新")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    private var titleText: String {
        if let s = vm.series { return s.name }
        if let l = vm.lib { return l.name }
        return server.name
    }

    // MARK: 首页：继续观看 + 最近添加 + 媒体库

    @ViewBuilder private var homeBody: some View {
        if !vm.resume.isEmpty {
            row(title: "继续观看", items: vm.resume) { it in
                if it.type == "Series" { Task { await vm.openSeries(it) } }
                else { detail = it }
            }
        }
        if !vm.latest.isEmpty {
            row(title: "最近添加", items: vm.latest) { it in
                if it.type == "Series" { Task { await vm.openSeries(it) } }
                else { detail = it }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("媒体库").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) {
                ForEach(vm.views) { v in
                    Button {
                        Task { await vm.openLibrary(v) }
                    } label: {
                        HStack(spacing: 10) {
                            AsyncImage(url: URL(string: v.pic)) { p in
                                if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) }
                                else { Color.gray.opacity(0.15).overlay(Image(systemName: "folder").foregroundStyle(.secondary)) }
                            }
                            .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.name).font(.callout).lineLimit(1)
                                Text(folderLabel(v)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func folderLabel(_ v: EmbyItem) -> String {
        switch v.type {
        case "CollectionFolder": return "媒体库"
        case "Folder": return "文件夹"
        case "UserView": return "视图"
        default: return v.type
        }
    }

    private func row(title: String, items: [EmbyItem], onTap: @escaping (EmbyItem) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items) { it in
                        EmbyPoster(item: it, width: 132)
                            .onTapGesture { onTap(it) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: 片库海报墙

    @ViewBuilder private var libraryBody: some View {
        if vm.items.isEmpty && !vm.loading {
            VStack(spacing: 8) {
                Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                Text(vm.hasFilter ? "没有符合筛选的片子" : "这个库里还没有片子").foregroundStyle(.secondary)
                if vm.hasFilter {
                    Button("清除筛选") {
                        vm.genres = []; vm.years = []; vm.ratings = []; vm.unplayed = false
                        Task { await vm.reload() }
                    }
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 60)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 14)], spacing: 18) {
                ForEach(vm.items) { it in
                    EmbyPoster(item: it, width: 128)
                        .onTapGesture {
                            if it.type == "Series" { Task { await vm.openSeries(it) } }
                            else { detail = it }
                        }
                        .contextMenu {
                            Button(it.played ? "标记为未看" : "标记为已看") { vm.togglePlayed(it) }
                            if it.type != "Series" { Button("详情") { detail = it } }
                        }
                }
            }
            if vm.items.count < vm.total {
                Button("加载更多（\(vm.items.count)/\(vm.total)）") { Task { await vm.loadMore() } }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
        }
    }

    // MARK: 剧集

    @ViewBuilder private var seriesBody: some View {
        if let s = vm.series {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    AsyncImage(url: URL(string: s.pic)) { p in
                        if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) }
                        else { Color.gray.opacity(0.15) }
                    }
                    .frame(width: 110, height: 165).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        if !s.remark.isEmpty { Text(s.remark).font(.caption).foregroundStyle(.secondary) }
                        if !s.genres.isEmpty {
                            Text(s.genres.prefix(3).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(s.overview).font(.callout).foregroundStyle(.secondary).lineLimit(6)
                        Spacer()
                        HStack {
                            if let next = vm.eps.first(where: { !$0.played && $0.progress > 0 }) ?? vm.eps.first(where: { !$0.played }) {
                                Button {
                                    vm.play(next, header: server.name)
                                } label: {
                                    Label(next.progress > 0 ? "继续第 \(next.index) 集" : "播放第一集", systemImage: "play.fill")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            Button(s.played ? "标记为未看" : "标记为已看") { vm.togglePlayed(s) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                Divider().padding(.vertical, 4)
                LazyVStack(spacing: 6) {
                    ForEach(vm.eps) { ep in
                        Button { vm.play(ep, header: server.name) } label: {
                            HStack(spacing: 10) {
                                AsyncImage(url: URL(string: ep.pic)) { p in
                                    if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) }
                                    else { Color.gray.opacity(0.2) }
                                }
                                .frame(width: 104, height: 58).clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(alignment: .bottom) {
                                    if ep.progress > 0 {
                                        GeometryReader { g in
                                            Rectangle().fill(Color.accentColor)
                                                .frame(width: g.size.width * ep.progress, height: 3)
                                        }.frame(height: 3)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("第 \(ep.index) 集 · \(ep.name)").font(.callout).lineLimit(1)
                                    Text(ep.remainText.isEmpty ? ep.runtimeText : ep.remainText)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if ep.played { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                Image(systemName: "play.circle").foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(ep.played ? "标记为未看" : "标记为已看") { vm.togglePlayed(ep) }
                        }
                    }
                }
            }
        }
    }

    // MARK: 搜索结果

    @ViewBuilder private var searchResults: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("搜索「\(query)」· \(results.count) 条").font(.headline)
            if results.isEmpty {
                Text("没有找到").foregroundStyle(.secondary).padding(.vertical, 40)
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 14)], spacing: 18) {
                    ForEach(results) { it in
                        EmbyPoster(item: it, width: 128)
                            .onTapGesture {
                                if it.type == "Series" { Task { await vm.openSeries(it) } }
                                else { detail = it }
                            }
                    }
                }
            }
        }
    }
}

// MARK: - 海报卡（带进度条 / 已看角标 / 悬停放大）

struct EmbyPoster: View {
    let item: EmbyItem
    var width: CGFloat = 132
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottom) {
                AsyncImage(url: URL(string: item.pic)) { p in
                    if let img = p.image {
                        img.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(Color.gray.opacity(0.15))
                            .overlay(Image(systemName: "film").foregroundStyle(.secondary))
                    }
                }
                .frame(width: width, height: width * 1.45)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(hover ? 0.35 : 0), lineWidth: 1))
                .shadow(color: .black.opacity(hover ? 0.35 : 0), radius: 8, y: 4)
                .scaleEffect(hover ? 1.03 : 1)

                if item.progress > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.black.opacity(0.5))
                            Rectangle().fill(Color.accentColor).frame(width: g.size.width * item.progress)
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 6).padding(.bottom, 5)
                }

                HStack {
                    Spacer()
                    if item.played {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                            .padding(4).background(.black.opacity(0.55), in: Circle()).padding(5)
                    } else if item.rating > 0 {
                        Text(String(format: "%.1f", item.rating))
                            .font(.caption2.bold()).foregroundStyle(.yellow)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4)).padding(5)
                    }
                }
            }
            Text(item.type == "Episode" && !item.seriesName.isEmpty ? item.seriesName : item.name)
                .font(.caption).lineLimit(1)
            HStack(spacing: 4) {
                if item.type == "Episode" {
                    Text("第 \(item.index) 集")
                }
                Text(item.remainText.isEmpty ? (item.type == "Episode" ? "" : item.remark) : item.remainText)
                if item.type != "Episode", item.remainText.isEmpty, !item.year.isEmpty, item.remark != item.year {
                    Text("· \(item.year)")
                }
            }
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - 筛选面板

struct EmbyFilterSheet: View {
    @ObservedObject var vm: EmbyVM
    var onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("筛选").font(.headline)
                Spacer()
                Button("清除") {
                    vm.genres = []; vm.years = []; vm.ratings = []; vm.unplayed = false
                }.buttonStyle(.borderless)
            }
            .padding(14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("只看未看", isOn: $vm.unplayed).toggleStyle(.switch)
                    if !vm.facetGenres.isEmpty { group("类型", values: vm.facetGenres, selected: $vm.genres) }
                    if !vm.facetYears.isEmpty { group("年份", values: vm.facetYears, selected: $vm.years) }
                    if !vm.facetRatings.isEmpty { group("分级", values: vm.facetRatings, selected: $vm.ratings) }
                }
                .padding(14)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("应用") { dismiss(); onApply() }.keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 420, height: 460)
    }

    private func group(_ title: String, values: [String], selected: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.bold())
            FlowChips(values: values, selected: selected)
        }
    }
}

/// 简单的自动换行标签组
struct FlowChips: View {
    let values: [String]
    @Binding var selected: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(values, id: \.self) { v in
                let on = selected.contains(v)
                Button {
                    if on { selected.removeAll { $0 == v } } else { selected.append(v) }
                } label: {
                    Text(v).font(.caption)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(on ? Color.accentColor.opacity(0.85) : Color(nsColor: .controlBackgroundColor))
                        .foregroundStyle(on ? .white : .primary)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 单片详情

struct EmbyDetailSheet: View {
    @ObservedObject var vm: EmbyVM
    let server: EmbyServer
    let item: EmbyItem
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [EmbyVersion] = []
    @State private var verIndex = 0

    private var backdrop: String {
        guard let ses = vm.ses else { return "" }
        return "\(ses.base)/emby/Items/\(item.id)/Images/Backdrop/0?maxWidth=1200&quality=90&api_key=\(ses.token)"
    }

    private var selectedSource: String? {
        versions.count > 1 ? versions[min(verIndex, versions.count - 1)].id : nil
    }

    private var current: EmbyVersion? {
        versions.isEmpty ? nil : versions[min(verIndex, versions.count - 1)]
    }

    private var directors: [EmbyPerson] { item.people.filter { $0.kind == "Director" } }
    private var writers: [EmbyPerson] { item.people.filter { $0.kind == "Writer" } }
    private var actors: [EmbyPerson] { item.people.filter { $0.kind == "Actor" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    overviewBlock
                    mediaBlock
                    peopleBlock
                }
                .padding(18)
            }
            .clipped()
            Divider()
            footer
        }
        .frame(width: 880, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            guard versions.isEmpty, let ses = vm.ses else { return }
            versions = await EmbyClient.versions(ses, itemId: item.id)
        }
    }

    // MARK: 顶部：背景图 + 海报 + 标题

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: URL(string: backdrop)) { p in
                if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) }
                else { LinearGradient(colors: [Color.black.opacity(0.35), Color.black.opacity(0.1)], startPoint: .top, endPoint: .bottom) }
            }
            .frame(height: 210).clipped()
            .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))

            HStack(alignment: .bottom, spacing: 16) {
                AsyncImage(url: URL(string: item.pic)) { p in
                    if let img = p.image { img.resizable().aspectRatio(contentMode: .fill) }
                    else { Color.gray.opacity(0.2) }
                }
                .frame(width: 128, height: 186)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.18), lineWidth: 1))
                .shadow(radius: 8, y: 4)

                VStack(alignment: .leading, spacing: 7) {
                    Text(item.name).font(.system(size: 24, weight: .bold)).foregroundStyle(.white).lineLimit(2)
                    if let tag = item.taglines.first, !tag.isEmpty {
                        Text(tag).font(.callout).italic().foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                    HStack(spacing: 9) {
                        chipText(item.year)
                        if item.rating > 0 { chipText(String(format: "★ %.1f", item.rating)) }
                        chipText(item.officialRating)
                        chipText(item.runtimeText)
                        chipText(item.genres.prefix(3).joined(separator: " / "))
                    }
                    formatBadges
                    if !item.studios.isEmpty {
                        Text(item.studios.prefix(2).joined(separator: " · "))
                            .font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
                .padding(.bottom, 6)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.bottom, 14)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white.opacity(0.9), .black.opacity(0.35))
            }
            .buttonStyle(.plain).padding(12).help("关闭")
        }
    }

    /// 画质徽章：杜比视界 / HDR10 / Atmos / 4K，一眼看到这条片源点亮了什么
    @ViewBuilder private var formatBadges: some View {
        if let v = current, !v.hdr.isEmpty || v.height >= 2000 || v.audios.contains(where: { ($0.title + $0.profile).lowercased().contains("atmos") }) {
            HStack(spacing: 6) {
                if v.hdr == "杜比视界" {
                    badge("杜比视界" + (v.dvProfile.isEmpty ? "" : " P\(v.dvProfile)"), tint: Color(red: 0.62, green: 0.48, blue: 0.12))
                } else if !v.hdr.isEmpty {
                    badge(v.hdr, tint: .white.opacity(0.22))
                }
                if v.height >= 2000 { badge("4K", tint: .white.opacity(0.16)) }
                if v.audios.contains(where: { ($0.title + $0.profile).lowercased().contains("atmos") }) {
                    badge("Atmos", tint: .white.opacity(0.16))
                }
            }
            .padding(.top, 1)
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(tint, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
    }

    private func chipText(_ s: String) -> some View {
        Group { if !s.isEmpty { Text(s) } }
            .font(.caption).foregroundStyle(.white.opacity(0.85))
    }

    // MARK: 简介

    private var overviewBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简介").font(.caption.bold()).foregroundStyle(.secondary)
            Text(item.overview.isEmpty ? "暂无简介" : item.overview)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 媒体信息

    private var mediaBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("媒体信息").font(.caption.bold()).foregroundStyle(.secondary)
                if versions.count > 1 {
                    Menu {
                        ForEach(Array(versions.enumerated()), id: \.offset) { i, v in
                            Button { verIndex = i } label: {
                                if i == verIndex { Label(v.label, systemImage: "checkmark") }
                                else { Text(v.label) }
                            }
                        }
                    } label: {
                        Label("版本 \(min(verIndex, versions.count - 1) + 1)/\(versions.count)", systemImage: "square.stack.3d.up")
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }

            if let v = current {
                VStack(alignment: .leading, spacing: 6) {
                    infoLine("视频", v.videoLine)
                    infoLine("文件", [v.container.uppercased(), v.label.components(separatedBy: " · ").last ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    if !v.audios.isEmpty {
                        infoLine("音轨", "", value: nil)
                        ForEach(v.audios) { a in
                            HStack(spacing: 6) {
                                Image(systemName: "speaker.wave.2").font(.system(size: 10)).foregroundStyle(.secondary)
                                Text(a.label).font(.caption)
                                if a.isDefault { Text("默认").font(.system(size: 9)).padding(.horizontal, 4).padding(.vertical, 1).background(Color.accentColor.opacity(0.18), in: Capsule()) }
                            }
                            .padding(.leading, 54)
                        }
                    }
                    if !v.subs.isEmpty {
                        infoLine("字幕", v.subs.map(\.label).joined(separator: " ／ "))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("正在读取媒体信息…").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func infoLine(_ key: String, _ value: String, value _: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key).font(.caption).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
            Text(value).font(.caption).textSelection(.enabled)
        }
    }

    // MARK: 演职员

    private var peopleBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !directors.isEmpty || !writers.isEmpty {
                HStack(spacing: 14) {
                    if !directors.isEmpty {
                        HStack(spacing: 5) {
                            Text("导演").font(.caption.bold()).foregroundStyle(.secondary)
                            Text(directors.map(\.name).joined(separator: "、")).font(.caption)
                        }
                    }
                    if !writers.isEmpty {
                        HStack(spacing: 5) {
                            Text("编剧").font(.caption.bold()).foregroundStyle(.secondary)
                            Text(writers.map(\.name).joined(separator: "、")).font(.caption)
                        }
                    }
                }
            }
            if !actors.isEmpty {
                Text("演员 · \(actors.count) 位").font(.caption.bold()).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(actors) { p in personCard(p) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func personCard(_ p: EmbyPerson) -> some View {
        VStack(spacing: 5) {
            AsyncImage(url: URL(string: p.pic)) { img in
                if let i = img.image { i.resizable().aspectRatio(contentMode: .fill) }
                else { Image(systemName: "person.fill").font(.title2).foregroundStyle(.tertiary) }
            }
            .frame(width: 66, height: 66)
            .background(Color.secondary.opacity(0.12))
            .clipShape(Circle())

            Text(p.name).font(.caption).lineLimit(1).frame(width: 76)
            Text(p.roleText).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).frame(width: 76)
        }
    }

    // MARK: 底部操作

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                let mid = selectedSource
                dismiss()
                vm.play(item, header: server.name, mediaSourceId: mid)
            } label: {
                Label(item.progress > 0 ? "从 \(Int(item.progress * 100))% 继续" : "播放", systemImage: "play.fill")
                    .frame(minWidth: 96)
            }
            .buttonStyle(.borderedProminent)

            Button(item.played ? "标记为未看" : "标记为已看") {
                vm.togglePlayed(item); dismiss()
            }
            .buttonStyle(.bordered)

            Spacer()

            if let v = current, !v.path.isEmpty {
                Text(v.path).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 360, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }
}
