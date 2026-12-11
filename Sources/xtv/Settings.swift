import SwiftUI
import AppKit

// MARK: - 设置键（AppKit 侧也读同一套）

enum SettingsKey {
    static let defaultEngine = "xtv.defaultEngine"      // auto / system / mpv
    static let autoFallback = "xtv.autoFallback"        // 系统内核失败时降级 mpv
    static let externalPlayer = "xtv.externalPlayer"    // 默认外部播放器 id
    static let cardSize = "xtv.cardSize"                // compact / normal / large
    static let rowMode = "xtv.rowMode"                  // grid / row
    static let showRemarks = "xtv.showRemarks"          // 卡片角标
    static let danmaku = "xtv.danmaku"                  // 自定义弹幕文件路径
    static let danmakuAPI = "xtv.danmakuAPI"            // 弹幕 API 地址（含 token）
    static let danmakuPreferMPV = "xtv.danmakuPreferMPV" // auto 内核时优先用 mpv（弹幕只能叠在 mpv 上）
}

// MARK: - 通用外观组件

struct SGroup<Content: View>: View {
    var title: String? = nil
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let t = title {
                Text(t).font(.caption).foregroundStyle(.secondary).padding(.leading, 6)
            }
            VStack(spacing: 0) { content }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}

struct SRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout)
                if let s = subtitle {
                    Text(s).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

struct SDivider: View {
    var body: some View { Divider().opacity(0.35).padding(.leading, 14) }
}

// MARK: - 设置窗口

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case source, playback, appearance, cloud, emby, data, engine, logs, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .source: return "配置源"
            case .playback: return "播放"
            case .appearance: return "界面"
            case .cloud: return "网盘"
            case .emby: return "Emby"
            case .data: return "数据"
            case .engine: return "引擎"
            case .logs: return "运行日志"
            case .about: return "关于"
            }
        }
        var icon: String {
            switch self {
            case .source: return "square.stack.3d.up"
            case .playback: return "play.rectangle"
            case .appearance: return "paintbrush"
            case .cloud: return "externaldrive.connected.to.line.below"
            case .emby: return "server.rack"
            case .data: return "externaldrive"
            case .engine: return "gearshape.2"
            case .logs: return "list.bullet.rectangle"
            case .about: return "info.circle"
            }
        }
    }

    @State private var tab: Tab = .source
    @State private var newSource = ""
    @State private var newLiveName = ""
    @State private var newLiveURL = ""
    @State private var prefs: [String: String] = [:]
    @State private var cacheBytes: Int64 = 0
    @State private var loginSite: CloudSite?
    @State private var showConfigCenter = false
    @State private var engineOK = false
    @State private var working = false
    @ObservedObject private var emby = EmbyStore.shared
    @ObservedObject private var logs = LogStore.shared
    @State private var embyName = ""
    @State private var embyHost = ""
    @State private var embyPort = ""
    @State private var embyHTTPS = false
    @State private var embyUser = ""
    @State private var embyPass = ""
    @State private var embyTesting = false
    @State private var embyMsg = ""
    @State private var embyEditing: UUID?      // 正在编辑哪一台，nil 表示新增
    @State private var onlyErrors = false
    @State private var danmakuPath = UserDefaults.standard.string(forKey: SettingsKey.danmaku) ?? ""
    @State private var danmakuAPI = UserDefaults.standard.string(forKey: SettingsKey.danmakuAPI) ?? ""
    @State private var danmakuProbe = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("返回")
                    }
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)

                Text("设置").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("改完直接关掉即可，都即时生效").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)

            Divider()

            HStack(spacing: 0) {
                List(Tab.allCases, selection: $tab) { t in
                    Label(t.title, systemImage: t.icon).tag(t)
                }
                .listStyle(.sidebar)
                .frame(width: 178)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        page
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: 800, height: 620)
        .sheet(item: $loginSite) { s in CloudLoginView(site: s) }
        .sheet(isPresented: $showConfigCenter) { ConfigCenterView() }
        .task { await refresh() }
    }

    @ViewBuilder
    private var page: some View {
        switch tab {
        case .source: sourcePage
        case .playback: playbackPage
        case .appearance: appearancePage
        case .cloud: cloudPage
        case .emby: embyPage
        case .data: dataPage
        case .engine: enginePage
        case .logs: logsPage
        case .about: aboutPage
        }
    }

    // MARK: 配置源

    private var sourcePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("配置源").font(.title2.bold())

            SGroup("已导入") {
                if store.sourceURLs.isEmpty {
                    SRow("还没有配置源", subtitle: "粘贴一个 TVBox 配置接口地址即可开始") { EmptyView() }
                } else {
                    ForEach(Array(store.sourceURLs.enumerated()), id: \.element) { i, url in
                        if i > 0 { SDivider() }
                        SRow(shortName(url), subtitle: "\(siteCount(url)) 个站点 · \(store.sourceKinds[url] ?? "待识别")") {
                            HStack(spacing: 8) {
                                Button {
                                    Task { await store.addSource(url: url) }
                                } label: { Image(systemName: "arrow.clockwise") }
                                    .buttonStyle(.borderless)
                                    .help("重新拉取")
                                Button(role: .destructive) {
                                    store.removeSource(url)
                                } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .help("移除")
                            }
                        }
                    }
                }
            }

            SGroup("添加") {
                HStack(spacing: 8) {
                    TextField("TVBox 配置接口（http…json）", text: $newSource)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { add() }
                    Button("添加") { add() }
                        .disabled(newSource.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(12)
            }

            SGroup("直播源") {
                if store.allLives.isEmpty {
                    SRow("还没有直播源", subtitle: "粘贴一个 m3u / txt 直播源地址") { EmptyView() }
                } else {
                    ForEach(Array(store.allLives.enumerated()), id: \.element) { i, live in
                        if i > 0 { SDivider() }
                        SRow(live.name, subtitle: URL(string: live.url)?.host ?? live.url) {
                            HStack(spacing: 8) {
                                Button {
                                    Task { await store.select(liveSource: live) }
                                } label: { Image(systemName: "play.circle") }
                                    .buttonStyle(.borderless)
                                    .help("播放这个源")
                                if store.customLives.contains(where: { $0.url == live.url }) {
                                    Button(role: .destructive) {
                                        store.removeLive(live)
                                    } label: { Image(systemName: "trash") }
                                        .buttonStyle(.borderless)
                                        .help("移除")
                                }
                            }
                        }
                    }
                }
            }

            SGroup("添加直播源") {
                HStack(spacing: 8) {
                    TextField("名称（可空）", text: $newLiveName).textFieldStyle(.roundedBorder).frame(width: 150)
                    TextField("m3u / txt 直播源地址", text: $newLiveURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addLive() }
                    Button("添加") { addLive() }
                        .disabled(newLiveURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(12)
            }

            SGroup("弹幕 API") {
                SRow("弹幕服务地址", subtitle: "不内置任何源，需自己填弹幕 API 地址（含 token）。播放时按「剧名 S01E01」自动匹配；留空则不出弹幕") {
                    EmptyView()
                }
                HStack(spacing: 8) {
                    TextField("https://你的弹幕服务地址/dm", text: $danmakuAPI)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            UserDefaults.standard.set(danmakuAPI.trimmingCharacters(in: .whitespaces), forKey: SettingsKey.danmakuAPI)
                        }
                        // 输入即保存：以前必须点按钮，点了输入框没按按钮就等于没配
                        .onChange(of: danmakuAPI) { _, v in
                            UserDefaults.standard.set(v.trimmingCharacters(in: .whitespaces), forKey: SettingsKey.danmakuAPI)
                        }
                    Button("保存并测试") {
                        let api = danmakuAPI.trimmingCharacters(in: .whitespaces)
                        guard !api.isEmpty else { danmakuProbe = "先在左边填地址"; return }
                        UserDefaults.standard.set(api, forKey: SettingsKey.danmakuAPI)
                        danmakuProbe = "测试中…"
                        Task {
                            do {
                                // 用一部一定有的剧测，走完整「匹配 → 取弹幕」链路
                                let id = try await DanmakuClient.match(base: api, fileName: "狂飙 S01E01", episode: "S01E01")
                                if let id {
                                    let xml = try await DanmakuClient.commentXML(base: api, episodeId: id)
                                    let n = xml.map { DanmakuAss.convert(xml: $0).components(separatedBy: "Dialogue:").count - 1 } ?? 0
                                    danmakuProbe = "接口正常：匹配到 episodeId=\(id)，弹幕 \(n) 条"
                                } else {
                                    danmakuProbe = "接口可访问，但测试片名没匹配到（源站可能临时不可用）"
                                }
                            } catch {
                                danmakuProbe = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                            }
                        }
                    }
                    .controlSize(.small)
                    Button("清空") {
                        danmakuAPI = ""
                        danmakuProbe = ""
                        UserDefaults.standard.set("", forKey: SettingsKey.danmakuAPI)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14).padding(.bottom, 4)
                if !danmakuProbe.isEmpty {
                    Text(danmakuProbe)
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 14).padding(.bottom, 6)
                }
            }

            SGroup("状态") {
                SRow("站点总数", subtitle: "含直播源 \(liveCount) 个") { Text("\(siteTotal)").monospacedDigit() }
                SDivider()
                SRow("爬虫引擎", subtitle: store.sidecarReady ? "已就绪" : "未启动") {
                    Circle().fill(store.sidecarReady ? Color.green : Color.orange).frame(width: 8, height: 8)
                }
            }
        }
    }

    // MARK: 播放

    private var playbackPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("播放").font(.title2.bold())

            SGroup("内核") {
                SRow("默认播放内核") {
                    Picker("", selection: Binding(
                        get: { PlayerEngine(rawValue: UserDefaults.standard.string(forKey: SettingsKey.defaultEngine) ?? "auto") ?? .auto },
                        set: { UserDefaults.standard.set($0.rawValue, forKey: SettingsKey.defaultEngine) }
                    )) {
                        ForEach(PlayerEngine.allCases) { e in Text(e.short).tag(e) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 320)
                }
                SDivider()
                SRow("AetherEngine · 双层杜比视界", subtitle: AetherKit.available ? "已内置，支持 Dolby Vision Profile 7 FEL 双层 + Atmos（选「Aether·杜比」内核生效）" : "初始化失败") {
                    Text(AetherKit.available ? "可用" : "缺失")
                        .foregroundStyle(AetherKit.available ? Color.secondary : Color.orange)
                }
                SDivider()
                SRow("系统内核失败时自动换 mpv", subtitle: "遇到不支持封装的链接时会无感切换") {
                    Toggle("", isOn: Binding(
                        get: { UserDefaults.standard.object(forKey: SettingsKey.autoFallback) as? Bool ?? true },
                        set: { UserDefaults.standard.set($0, forKey: SettingsKey.autoFallback) }
                    )).labelsHidden()
                }
                SDivider()
                SRow("弹幕优先用 mpv", subtitle: "弹幕只能叠在 mpv 上；关掉后 auto 会回到系统内核，弹幕不显示") {
                    Toggle("", isOn: Binding(
                        get: { UserDefaults.standard.object(forKey: SettingsKey.danmakuPreferMPV) as? Bool ?? true },
                        set: { UserDefaults.standard.set($0, forKey: SettingsKey.danmakuPreferMPV) }
                    )).labelsHidden()
                }
                SDivider()
                SRow("mpv 内核", subtitle: MPVEngine.available ? "已内置 0.42，随包分发" : "未找到，MKV 可能播不了") {
                    Text(MPVEngine.available ? "可用" : "缺失")
                        .foregroundStyle(MPVEngine.available ? Color.secondary : Color.orange)
                }
            }

            SGroup("弹幕") {
                SRow("本地弹幕文件", subtitle: danmakuPath.isEmpty ? "未设置 · 备用：选一个 .ass / .srt 弹幕字幕（弹幕 API 在「配置源」页配置）" : danmakuPath) {
                    HStack(spacing: 8) {
                        Button("选择…") { pickDanmaku() }.controlSize(.small)
                        if !danmakuPath.isEmpty {
                            Button("清除") {
                                danmakuPath = ""
                                UserDefaults.standard.removeObject(forKey: SettingsKey.danmaku)
                            }.controlSize(.small)
                        }
                    }
                }
            }

            SGroup("外部播放器") {
                SRow("用其他播放器打开", subtitle: "播放窗口标题栏和选集右键里都能选") {
                    Menu {
                        Button("不指定") { UserDefaults.standard.removeObject(forKey: SettingsKey.externalPlayer) }
                        ForEach(ExternalPlayer.installedList) { p in
                            Button(p.name) { UserDefaults.standard.set(p.id, forKey: SettingsKey.externalPlayer) }
                        }
                    } label: {
                        Text(currentExternal).foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 150)
                }
                if ExternalPlayer.installedList.isEmpty {
                    SDivider()
                    SRow("本机未检测到 VLC / IINA / Infuse", subtitle: "装一个后这里会自动出现") { EmptyView() }
                } else {
                    ForEach(ExternalPlayer.installedList) { p in
                        SDivider()
                        SRow(p.name) { Text("已安装").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    // MARK: 界面

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("界面").font(.title2.bold())

            SGroup("站点页") {
                SRow("卡片大小") {
                    Picker("", selection: Binding(
                        get: { UserDefaults.standard.string(forKey: SettingsKey.cardSize) ?? "normal" },
                        set: { UserDefaults.standard.set($0, forKey: SettingsKey.cardSize) }
                    )) {
                        Text("紧凑").tag("compact")
                        Text("标准").tag("normal")
                        Text("大").tag("large")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                SDivider()
                SRow("列表样式") {
                    Picker("", selection: Binding(
                        get: { UserDefaults.standard.string(forKey: SettingsKey.rowMode) ?? "grid" },
                        set: { UserDefaults.standard.set($0, forKey: SettingsKey.rowMode) }
                    )) {
                        Text("网格").tag("grid")
                        Text("横向").tag("row")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }
                SDivider()
                SRow("显示封面角标", subtitle: "卡片右下角的「更新至 xx 集」") {
                    Toggle("", isOn: Binding(
                        get: { UserDefaults.standard.object(forKey: SettingsKey.showRemarks) as? Bool ?? true },
                        set: { UserDefaults.standard.set($0, forKey: SettingsKey.showRemarks) }
                    )).labelsHidden()
                }
            }

            Text("改动立即生效，不需要重启。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: 网盘

    private var cloudPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("网盘").font(.title2.bold())

            SGroup("登录状态") {
                ForEach(Array(CloudSite.allCases.enumerated()), id: \.element) { i, s in
                    if i > 0 { SDivider() }
                    SRow(s.name, subtitle: cloudReady(s) ? "Cookie 已配置" : "未登录 · 网盘类站点无法播放") {
                        HStack(spacing: 10) {
                            Circle().fill(cloudReady(s) ? Color.green : Color.orange).frame(width: 8, height: 8)
                            Button(cloudReady(s) ? "重新登录" : "登录") {
                                loginSite = s
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            if cloudReady(s) {
                                Button("清除") {
                                    Task { await clearCloud(s) }
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button("打开登录页") {
                    loginSite = store.pendingCloud ?? .quark
                }
                .buttonStyle(.borderedProminent)
                Button("刷新状态") { Task { await refresh() } }
                Spacer()
            }

            SGroup("站点参数") {
                SRow("配置中心", subtitle: "往爬虫的 prefs 里写键值（服务器地址、账号、授权码）") {
                    Button("打开") { showConfigCenter = true }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }

            HStack(spacing: 10) {
                Button("打开配置中心") { showConfigCenter = true }
                    .buttonStyle(.bordered)
                Spacer()
            }

            Text("这批源里绝大多数片子走网盘直链，Cookie 是源自己要求的，和 TVBox 一致；站点私有参数在配置中心里填。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Emby

    private var embyPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Emby 服务器").font(.title2.bold())
            Text("原生对接 Emby REST API。填服务器主机、端口和账号密码即可，登录后自动缓存，下次免登录。")
                .font(.caption).foregroundStyle(.secondary)

            SGroup("已添加") {
                if emby.servers.isEmpty {
                    SRow("还没有 Emby 服务器", subtitle: "在下面添加一个") { EmptyView() }
                } else {
                    ForEach(Array(emby.servers.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { SDivider() }
                        SRow(s.name, subtitle: s.base) {
                            HStack(spacing: 8) {
                                Button {
                                    store.select(emby: s); dismiss()
                                } label: { Image(systemName: "play.circle") }
                                    .buttonStyle(.borderless).help("打开浏览")
                                Button {
                                    fillEmbyForm(from: s)
                                } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless).help("编辑这台服务器")
                                Button(role: .destructive) {
                                    if embyEditing == s.id { embyEditing = nil; clearEmbyForm() }
                                    emby.remove(s)
                                } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).help("移除")
                            }
                        }
                    }
                }
            }

            SGroup(embyEditing == nil ? "添加服务器" : "编辑服务器") {
                VStack(spacing: 8) {
                    TextField("名称（如 家里 Emby）", text: $embyName).textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) {
                        TextField("主机（如 192.168.1.10 或 xxx.com）", text: $embyHost).textFieldStyle(.roundedBorder)
                        TextField("端口", text: $embyPort).textFieldStyle(.roundedBorder).frame(width: 90)
                        Toggle("HTTPS", isOn: $embyHTTPS).toggleStyle(.checkbox)
                    }
                    HStack(spacing: 8) {
                        TextField("用户名", text: $embyUser).textFieldStyle(.roundedBorder)
                        SecureField("密码", text: $embyPass).textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Button(embyTesting ? "测试中…" : (embyEditing == nil ? "测试并添加" : "保存修改")) {
                            Task { await addEmby() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(embyTesting || embyHost.isEmpty)
                        if embyEditing != nil {
                            Button("取消") { embyEditing = nil; clearEmbyForm(); embyMsg = "" }
                                .buttonStyle(.borderless)
                        }
                        if !embyMsg.isEmpty {
                            Text(embyMsg).font(.caption)
                                .foregroundStyle(embyMsg.hasPrefix("✓") ? Color.green : Color.orange)
                        }
                        Spacer()
                    }
                }.padding(12)
            }
        }
    }

    /// 把某台服务器回填进表单，改成编辑态
    private func fillEmbyForm(from s: EmbyServer) {
        embyEditing = s.id
        embyName = s.name
        embyHTTPS = s.url.lowercased().hasPrefix("https://")
        if let u = URL(string: s.url) {
            embyHost = u.host ?? s.url
            embyPort = u.port.map(String.init) ?? ""
        } else {
            embyHost = s.url
            embyPort = ""
        }
        embyUser = s.username
        embyPass = s.password
        embyMsg = ""
    }

    private func clearEmbyForm() {
        embyName = ""; embyHost = ""; embyPort = ""; embyUser = ""; embyPass = ""; embyHTTPS = false
    }

    private func addEmby() async {
        embyTesting = true; embyMsg = ""
        let host = embyHost.trimmingCharacters(in: .whitespaces)
        let scheme = embyHTTPS ? "https" : "http"
        let port = embyPort.trimmingCharacters(in: .whitespaces)
        let url = port.isEmpty ? "\(scheme)://\(host)" : "\(scheme)://\(host):\(port)"
        var s = EmbyServer(name: embyName.isEmpty ? host : embyName, url: url,
                           username: embyUser.trimmingCharacters(in: .whitespaces),
                           password: embyPass)
        let editing = embyEditing
        if let eid = editing, let old = emby.servers.first(where: { $0.id == eid }) {
            s.id = old.id
            s.apiKey = old.apiKey
        }
        do {
            let ses = try await EmbyClient.authenticate(s)
            s.token = ses.token
            s.userId = ses.userId
            if editing != nil {
                emby.update(s)
                embyMsg = "✓ 已保存修改"
                embyEditing = nil
            } else {
                emby.add(s)
                embyMsg = "✓ 连接成功"
            }
            clearEmbyForm()
            LogStore.shared.info("Emby", s.name, editing == nil ? "已连接" : "已更新")
        } catch {
            embyMsg = "连接失败：\(error.localizedDescription)"
            LogStore.shared.error("Emby", s.name, embyMsg)
        }
        embyTesting = false
    }

    private func pickDanmaku() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "ass")!, .init(filenameExtension: "srt")!]
        panel.allowsMultipleSelection = false
        panel.message = "选择弹幕字幕文件（.ass / .srt）"
        if panel.runModal() == .OK, let url = panel.url {
            danmakuPath = url.path
            UserDefaults.standard.set(url.path, forKey: SettingsKey.danmaku)
        }
    }

    // MARK: 运行日志

    private var logsPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("运行日志").font(.title2.bold())
                Spacer()
                Toggle("只看失败", isOn: $onlyErrors).toggleStyle(.checkbox).font(.caption)
                Button("清空") { logs.clear() }.controlSize(.small)
                Button("引擎日志") { NSWorkspace.shared.open(URL(fileURLWithPath: logPath)) }.controlSize(.small)
            }
            Text("记录播放 / 搜索 / 加载 / Emby 的失败原因，最多保留 300 条。")
                .font(.caption).foregroundStyle(.secondary)
            let shown = onlyErrors ? logs.entries.filter { $0.level == "error" } : logs.entries
            if shown.isEmpty {
                Spacer()
                Text("暂无记录").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(shown) { e in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Circle().fill(e.level == "error" ? Color.red : (e.level == "warn" ? Color.orange : Color.gray)).frame(width: 6, height: 6)
                                    Text(e.category).font(.caption.bold())
                                    Text(e.site).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Text(Self.logTime(e.date)).font(.caption2).foregroundStyle(.tertiary)
                                }
                                Text(e.message).font(.caption).foregroundStyle(.secondary)
                                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(8)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
    }

    private static func logTime(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; return f.string(from: d)
    }

    // MARK: 数据

    private var dataPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("数据").font(.title2.bold())

            SGroup("占用") {
                SRow("缓存总计", subtitle: cachePath) { Text(byteText(cacheBytes)).monospacedDigit() }
            }

            SGroup("清理") {
                SRow("爬虫缓存", subtitle: "已下载的 spider jar 与转换产物，删掉会重新下载") {
                    Button("清空") { Task { await clearDir("spiders") } }
                        .controlSize(.small)
                }
                SDivider()
                SRow("网盘登录信息", subtitle: "清除所有网盘 Cookie") {
                    Button("清空") { Task { await clearAllCloud() } }
                        .controlSize(.small)
                }
                SDivider()
                SRow("移除全部配置源", subtitle: "回到白板状态，下次启动只显示输入框") {
                    Button("移除", role: .destructive) {
                        for u in store.sourceURLs { store.removeSource(u) }
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: 引擎

    private var enginePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("解析引擎").font(.title2.bold())

            SGroup("运行状态") {
                SRow("引擎", subtitle: "本地 Java 进程，只监听 127.0.0.1") {
                    Text(engineOK ? "运行中" : "未运行")
                        .foregroundStyle(engineOK ? Color.green : Color.orange)
                }
                SDivider()
                SRow("端口") { Text(verbatim: "\(Sidecar.shared.port)").monospacedDigit().foregroundStyle(.secondary) }
                SDivider()
                SRow("日志", subtitle: logPath) {
                    HStack(spacing: 8) {
                        Button("打开") { NSWorkspace.shared.open(URL(fileURLWithPath: logPath)) }
                            .controlSize(.small)
                        Button(working ? "重启中…" : "重启") { Task { await restart() } }
                            .controlSize(.small)
                            .disabled(working)
                    }
                }
            }

            SGroup("组件") {
                SRow("mpv", subtitle: "内置内核，独立窗口播放") { Text(MPVEngine.available ? "0.42" : "—").foregroundStyle(.secondary) }
                SDivider()
                SRow("Java", subtitle: "内置精简 JRE（jlink）") { Text("17").foregroundStyle(.secondary) }
                SDivider()
                SRow("Guard 源", subtitle: "预解包的加密爬虫实现") { Text("98 站点").foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: 关于

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 34, weight: .light))
                VStack(alignment: .leading, spacing: 2) {
                    Text("xtv").font(.title2.bold())
                    Text("macOS 原生 TVBox 播放器").font(.caption).foregroundStyle(.secondary)
                }
            }

            SGroup("版本") {
                SRow("应用") {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0")
                        .foregroundStyle(.secondary)
                }
                SDivider()
                SRow("构建") { Text(buildDate).foregroundStyle(.secondary) }
                SDivider()
                SRow("架构") { Text("Apple Silicon (arm64)").foregroundStyle(.secondary) }
            }

            SGroup("说明") {
                Text("空壳播放器：不内置任何内容，所有片源都来自你自己导入的配置。仅供个人学习与自用。")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
    }

    // MARK: - 数据方法

    private var siteTotal: Int { store.configs.reduce(0) { $0 + $1.sites.count } }
    private var liveCount: Int { store.configs.reduce(0) { $0 + $1.lives.count } }

    private var currentExternal: String {
        guard let id = UserDefaults.standard.string(forKey: SettingsKey.externalPlayer),
              let p = ExternalPlayer.known.first(where: { $0.id == id }) else { return "不指定" }
        return p.name
    }

    private func shortName(_ url: String) -> String {
        if let u = URL(string: url) { return u.lastPathComponent.isEmpty ? u.host ?? url : u.lastPathComponent }
        return url
    }

    private func siteCount(_ url: String) -> Int {
        store.configs.first { $0.sourceURL == url }?.sites.count ?? 0
    }

    private func cloudReady(_ s: CloudSite) -> Bool {
        s.prefKeys.contains { !(prefs[$0] ?? "").isEmpty }
    }

    private var cachePath: String {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("xtv").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("xtv")
    }

    private var logPath: String {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("xtvd.log").path
    }

    private var buildDate: String {
        if let d = Bundle.main.infoDictionary?["BuildDate"] as? String { return d }
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        if let p = Bundle.main.executableURL?.path,
           let attrs = try? FileManager.default.attributesOfItem(atPath: p),
           let d = attrs[.modificationDate] as? Date {
            return fmt.string(from: d)
        }
        return fmt.string(from: Date())
    }

    private func byteText(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .file
        return f.string(fromByteCount: n)
    }

    private func addLive() {
        store.addLive(name: newLiveName, url: newLiveURL)
        newLiveName = ""
        newLiveURL = ""
    }

    private func add() {
        let u = newSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return }
        newSource = ""
        Task { await store.addSource(url: u) }
    }

    private func refresh() async {
        engineOK = await Sidecar.shared.health()
        prefs = await Sidecar.shared.dumpPrefs()
        cacheBytes = dirSize(cacheDir)
    }

    private func restart() async {
        working = true
        defer { working = false }
        store.statusMessage = "正在重启解析引擎…"
        do {
            try await Sidecar.shared.restart()
            if let sp = store.configs.first?.spider, !sp.isEmpty {
                try await Sidecar.shared.loadSpider(sp)
            }
            store.sidecarReady = true
            store.statusMessage = "解析引擎已重启"
        } catch {
            store.statusMessage = "重启失败：\(error.localizedDescription)"
        }
        await refresh()
    }

    private func clearDir(_ name: String) async {
        try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(name))
        await refresh()
    }

    private func clearCloud(_ s: CloudSite) async {
        for k in s.prefKeys { try? await Sidecar.shared.setPref(key: k, value: "") }
        await refresh()
    }

    private func clearAllCloud() async {
        for s in CloudSite.allCases {
            for k in s.prefKeys { try? await Sidecar.shared.setPref(key: k, value: "") }
        }
        await refresh()
    }

    private func dirSize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in en {
            if let v = try? f.resourceValues(forKeys: [.fileSizeKey]), let s = v.fileSize { total += Int64(s) }
        }
        return total
    }
}
