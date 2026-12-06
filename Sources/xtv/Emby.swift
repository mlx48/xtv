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
}

// 登录后得到的会话，所有请求带着它走
struct EmbySession {
    let base: String
    let token: String        // AccessToken 或 API Key，都放 X-Emby-Token 头
    let userId: String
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
        "MediaBrowser Client=\"xtv\", Device=\"Mac\", DeviceId=\"xtv-\(ProcessInfo.processInfo.processIdentifier)\", Version=\"1.0\""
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

    static func items(_ ses: EmbySession, parentId: String?, types: String, search: String? = nil) async throws -> [EmbyItem] {
        var url = "\(ses.base)/emby/Users/\(ses.userId)/Items?Recursive=true&SortBy=SortName&SortOrder=Ascending&Fields=Overview,ProductionYear,PrimaryImageAspectRatio&ImageTypeLimit=1&EnableImageTypes=Primary"
        if let p = parentId { url += "&ParentId=\(p)" }
        if !types.isEmpty { url += "&IncludeItemTypes=\(types)" }
        if let q = search, !q.isEmpty { url += "&SearchTerm=\(q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q)" }
        let j = try await req(url, session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return arr.map { map($0, ses) }
    }

    static func views(_ ses: EmbySession) async throws -> [EmbyItem] {
        let j = try await req("\(ses.base)/emby/Users/\(ses.userId)/Views", session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return arr.map { map($0, ses) }
    }

    static func episodes(_ ses: EmbySession, seriesId: String) async throws -> [EmbyItem] {
        let j = try await req("\(ses.base)/emby/Shows/\(seriesId)/Episodes?UserId=\(ses.userId)&Fields=Overview,ProductionYear", session: ses)
        let arr = j["Items"] as? [[String: Any]] ?? []
        return arr.map { map($0, ses) }
    }

    static func playURL(_ ses: EmbySession, itemId: String) async throws -> String {
        let body = try? JSONSerialization.data(withJSONObject: ["DeviceProfile": ["MaxStreamingBitrate": 40000000]])
        let j = try await req("\(ses.base)/emby/Items/\(itemId)/PlaybackInfo?UserId=\(ses.userId)", session: ses, method: "POST", body: body)
        if let sources = j["MediaSources"] as? [[String: Any]], let first = sources.first {
            if let d = first["DirectStreamUrl"] as? String, !d.isEmpty {
                return ses.base + (d.hasPrefix("/") ? d : "/" + d)
            }
            if let t = first["TranscodingUrl"] as? String, !t.isEmpty {
                return ses.base + (t.hasPrefix("/") ? t : "/" + t)
            }
        }
        return "\(ses.base)/emby/Videos/\(itemId)/stream?static=true&api_key=\(ses.token)"
    }

    static func map(_ d: [String: Any], _ ses: EmbySession) -> EmbyItem {
        let id = d["Id"] as? String ?? ""
        let type = d["Type"] as? String ?? ""
        let year = (d["ProductionYear"] as? Int).map(String.init) ?? ""
        let idx = d["IndexNumber"] as? Int
        var remark = year
        if type == "Episode", let e = idx { remark = "第\(e)集" }
        if type == "Series", let sc = d["ChildCount"] as? Int { remark = "\(sc) 集" }
        return EmbyItem(
            id: id,
            name: d["Name"] as? String ?? "",
            type: type,
            year: year,
            overview: d["Overview"] as? String ?? "",
            pic: "\(ses.base)/emby/Items/\(id)/Images/Primary?maxHeight=420&api_key=\(ses.token)",
            seriesId: d["SeriesId"] as? String,
            remark: remark)
    }
}

// MARK: - Emby 浏览视图

struct EmbyView: View {
    @EnvironmentObject var store: AppStore
    let server: EmbyServer
    @State private var ses: EmbySession?
    @State private var views: [EmbyItem] = []
    @State private var lib: EmbyItem?
    @State private var items: [EmbyItem] = []
    @State private var series: EmbyItem?
    @State private var eps: [EmbyItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if lib != nil || series != nil {
                    Button { back() } label: { Image(systemName: "chevron.left") }.buttonStyle(.borderless)
                }
                Text(title).font(.title3.bold())
                Spacer()
                TextField("搜索本片库…", text: $query)
                    .textFieldStyle(.roundedBorder).frame(width: 200)
                    .onSubmit { Task { await search() } }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            if loading { Spacer(); ProgressView().frame(maxWidth: .infinity); Spacer() }
            else if let e = error {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                    Text(e).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重试") { Task { await load() } }
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView { content.padding(18) }
            }
        }
        .task { await load() }
    }

    private var title: String {
        if let s = series { return s.name }
        if let l = lib { return l.name }
        return server.name
    }

    @ViewBuilder private var content: some View {
        if series != nil {
            LazyVStack(spacing: 6) {
                ForEach(eps) { ep in
                    Button { Task { await play(ep) } } label: {
                        HStack(spacing: 10) {
                            AsyncImage(url: URL(string: ep.pic)) { img in img.resizable().aspectRatio(contentMode: .fill) }
                                placeholder: { Color.gray.opacity(0.2) }
                                .frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ep.name).font(.callout).lineLimit(1)
                                Text(ep.remark).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "play.circle").foregroundStyle(.secondary)
                        }.padding(8).background(Color(nsColor: .controlBackgroundColor).opacity(0.5)).clipShape(RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
            }
        } else if lib != nil {
            grid(items) { it in Task { await open(it) } }
        } else {
            grid(views) { it in lib = it; Task { await loadItems() } }
        }
    }

    private func grid(_ arr: [EmbyItem], onTap: @escaping (EmbyItem) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 16) {
            ForEach(arr) { it in
                let v = Vod(id: it.id, name: it.name, pic: it.pic, remarks: it.remark, typeName: it.type, year: it.year)
                VodCard(vod: v).onTapGesture { onTap(it) }
            }
        }
    }

    private func back() {
        if series != nil { series = nil; eps = [] }
        else if lib != nil { lib = nil; items = [] }
    }

    private func load() async {
        loading = true; error = nil
        do {
            let s = try await EmbyClient.authenticate(server)
            ses = s
            // 把登录换到的 token/userId 缓存回配置，下次免登录
            var sv = server
            sv.token = s.token; sv.userId = s.userId
            EmbyStore.shared.update(sv)
            views = try await EmbyClient.views(s)
            if views.isEmpty { error = "这个账号看不到任何媒体库" }
        } catch {
            self.error = "连接失败：\(error.localizedDescription)"
            LogStore.shared.error("Emby", server.name, self.error ?? "")
        }
        loading = false
    }

    private func loadItems() async {
        guard let l = lib, let s = ses else { return }
        loading = true; error = nil
        do { items = try await EmbyClient.items(s, parentId: l.id, types: "Movie,Series") }
        catch { self.error = error.localizedDescription; LogStore.shared.error("Emby", server.name, self.error ?? "") }
        loading = false
    }

    private func search() async {
        guard let l = lib, let s = ses else { return }
        loading = true
        items = (try? await EmbyClient.items(s, parentId: l.id, types: "Movie,Series", search: query)) ?? []
        loading = false
    }

    private func open(_ it: EmbyItem) async {
        if it.type == "Series" {
            series = it; loading = true
            if let s = ses { eps = (try? await EmbyClient.episodes(s, seriesId: it.id)) ?? [] }
            loading = false
        } else {
            await play(it)
        }
    }

    private func play(_ it: EmbyItem) async {
        guard let s = ses else { return }
        do {
            let url = try await EmbyClient.playURL(s, itemId: it.id)
            // Emby 直链常是 mkv/hevc 封装，系统内核常只出声不出画面，统一走 mpv 全格式解码
            PlayerWindow.shared.play(url: url, title: "\(server.name) · \(it.name)", headers: [:], engine: .mpv)
            // 弹幕：剧集用「剧名 集名」匹配，电影用片名
            let dmName = series.map { "\($0.name) \(it.name)" } ?? it.name
            PlayerWindow.shared.loadDanmaku(vodName: dmName, episode: it.name)
        } catch {
            store.statusMessage = "Emby 取播放地址失败：\(error.localizedDescription)"
            LogStore.shared.error("播放", server.name, "Emby \(it.name): \(error.localizedDescription)")
        }
    }
}