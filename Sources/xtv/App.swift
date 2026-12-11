import SwiftUI
import AppKit

@main
struct XTVApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("xtv") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1080, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 上一次如果崩溃/强退，内置 mpv 会变成孤儿窗口留在 Dock 里
        MPVEngine.killOrphans()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // mpv 与 sidecar 都是独立进程，正常退出必须显式收掉
        MPVEngine.shared.stop()
        Sidecar.shared.stop()
    }
}

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    @State private var showSourceManager = false
    @State private var showSettings = false
    @State private var showDirectPlay = false
    @State private var directURL = ""

    var body: some View {
        Group {
            if store.configs.isEmpty && store.searchResults == nil {
                LaunchView()
            } else {
                LibraryView(showSourceManager: $showSourceManager,
                            showSettings: $showSettings,
                            showDirectPlay: $showDirectPlay,
                            directURL: $directURL)
            }
        }
        .navigationTitle("xtv")
        .task { _ = AetherKit.available }
        .sheet(isPresented: $showSourceManager) { SourceManagerView().environmentObject(store) }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .alert("出错了", isPresented: .init(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            if let cloud = store.pendingCloud {
                Button("去登录\(cloud.name)网盘") {
                    store.errorMessage = nil
                    store.openCloudLogin = cloud
                }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .sheet(item: $store.openCloudLogin) { site in
            CloudLoginView(site: site).environmentObject(store)
        }
        .alert("直接播放", isPresented: $showDirectPlay) {
            TextField("m3u8 / mp4 链接", text: $directURL)
            Button("播放") {
                PlayerWindow.shared.play(url: directURL, title: "直接播放", headers: [:])
                directURL = ""
            }
            Button("取消", role: .cancel) {}
        }
    }
}

// MARK: - 首屏：空壳，只等一个源

struct LaunchView: View {
    @EnvironmentObject var store: AppStore
    @State private var input = ""
    @State private var showSettings = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(.secondary)
                Text("xtv").font(.system(size: 30, weight: .semibold)).tracking(1)
                Text("空壳播放器 · 不内置任何内容")
                    .font(.callout).foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    TextField("输入 TVBox 配置接口地址（http…json）", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 14))
                        .focused($focused)
                        .onSubmit { importSource() }
                    Button("导入") { importSource() }
                        .buttonStyle(.borderedProminent)
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Button {
                    pickFile()
                } label: {
                    Text("或从本地配置文件导入…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .frame(width: 460)
            .padding(.top, 34)

            if store.busy {
                ProgressView().controlSize(.small).padding(.top, 18)
            }
            if !store.statusMessage.isEmpty {
                Text(store.statusMessage)
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 14).padding(.horizontal, 40)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button { showSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(16)
            .help("设置")
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(store) }
        .onAppear { focused = true }
    }

    func importSource() {
        let url = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        Task {
            await store.addSource(url: url)
            if !store.configs.isEmpty { input = "" }
        }
    }

    func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let u = panel.url {
            Task { await store.addLocalSource(fileURL: u) }
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var emby = EmbyStore.shared
    @Binding var showSourceManager: Bool
    @Binding var showSettings: Bool
    @Binding var showDirectPlay: Bool
    @Binding var directURL: String

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if store.busy { ProgressView().controlSize(.small) }
                TextField("全站搜索片名…", text: $store.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                    .onSubmit { Task { await store.aggregateSearch() } }
                    .disabled(store.configs.isEmpty)
                    .help("回车在所有站点里并行搜索，同名影片合并")
                Button { showDirectPlay = true } label: { Image(systemName: "link") }
                    .help("直接播放链接")
                Button { showSourceManager = true } label: { Image(systemName: "plus.rectangle.on.folder") }
                    .help("管理源")
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .help("设置")
            }
        }
        .overlay(alignment: .bottom) { statusBar }
        .sheet(item: $store.detailVod) { vod in
            DetailView(vod: vod).environmentObject(store)
        }
    }

    private var selection: Binding<String?> {
        Binding(
            get: {
                if let e = store.selectedEmby { return "emby:" + e.id.uuidString }
                return store.selectedLiveSource.map { "live:" + $0.id } ?? store.selectedSite?.key
            },
            set: { key in
                guard let key else { return }
                if key.hasPrefix("emby:") {
                    let id = String(key.dropFirst(5))
                    if let s = EmbyStore.shared.servers.first(where: { $0.id.uuidString == id }) {
                        store.select(emby: s)
                    }
                } else if key == "history" {
                    store.openHistory()
                } else if key.hasPrefix("live:") {
                    let id = String(key.dropFirst(5))
                    if let live = store.allLives.first(where: { $0.id == id }) {
                        Task { await store.select(liveSource: live) }
                    }
                } else if let site = store.configs.flatMap(\.sites).first(where: { $0.key == key }) {
                    Task { await store.select(site: site) }
                }
            }
        )
    }

    var sidebar: some View {
        List(selection: selection) {
            Section {
                Label("观看历史", systemImage: "clock.arrow.circlepath")
                    .badge(store.history.count)
                    .contentShape(Rectangle())
                    .tag("history")
            }
            if !store.allLives.isEmpty {
                Section("直播") {
                    ForEach(store.allLives) { live in
                        Label(live.name, systemImage: "antenna.radiowaves.left.and.right")
                            .contentShape(Rectangle())
                            .tag("live:" + live.id)
                    }
                }
            }
            if !emby.servers.isEmpty {
                Section("Emby") {
                    ForEach(emby.servers) { s in
                        Label(s.name, systemImage: "server.rack")
                            .contentShape(Rectangle())
                            .tag("emby:" + s.id.uuidString)
                    }
                }
            }
            Section("站点") {
                ForEach(store.configs.flatMap(\.sites)) { site in
                    HStack {
                        Text(site.name).lineLimit(1)
                        Spacer()
                        if site.isSpider {
                            Circle().fill(store.sidecarReady ? Color.green : Color.orange).frame(width: 6, height: 6)
                        }
                    }
                    .contentShape(Rectangle())
                    .tag(site.key)
                }
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 220)
    }

    @ViewBuilder
    var detail: some View {
        if store.showHistory {
            HistoryView()
        } else if store.aggActive {
            AggSearchView()
        } else if let e = store.selectedEmby {
            EmbyView(server: e).id(e.id)
        } else if store.selectedLiveSource != nil {
            LiveView()
        } else if let site = store.selectedSite {
            SiteView(site: site)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "sidebar.left").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("从左侧选一个站点或直播源").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var statusBar: some View {
        HStack {
            Circle().fill(store.sidecarReady ? Color.green : Color.gray).frame(width: 7, height: 7)
            Text(store.statusMessage.isEmpty ? (store.sidecarReady ? "引擎就绪" : "引擎未启动（jar 站点不可用）") : store.statusMessage)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(MPVEngine.available ? "mpv 内核可用" : "mpv 内核缺失")
                .font(.caption2)
                .foregroundStyle(MPVEngine.available ? Color.secondary : Color.orange)
            Circle().fill(MPVEngine.available ? Color.green : Color.orange).frame(width: 6, height: 6)
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(.ultraThinMaterial)
    }
}

// MARK: - 聚合搜索结果（LibreTV 式：同名合并、多源可选）

struct AggSearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var pick: AggGroup?
    @AppStorage(SettingsKey.cardSize) private var cardSize = "normal"

    private var gridMin: CGFloat {
        switch cardSize {
        case "compact": return 118
        case "large": return 200
        default: return 150
        }
    }
    private var cardHeight: CGFloat {
        switch cardSize {
        case "compact": return 166
        case "large": return 282
        default: return 210
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("聚合搜索「\(store.aggKeyword)」：\(store.aggGroups.count) 部")
                    .font(.headline)
                if store.aggSearching {
                    ProgressView().controlSize(.small)
                    Text("站点 \(store.aggDone)/\(store.aggTotal)")
                        .font(.caption).foregroundStyle(.secondary)
                } else if store.aggFailCount > 0 {
                    Text("\(store.aggFailCount) 个源没响应")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("返回站点") { store.aggActive = false }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMin, maximum: gridMin + 42), spacing: 14)], spacing: 16) {
                    ForEach(store.aggGroups) { g in
                        VodCard(vod: Vod(id: g.key, name: g.name, pic: g.pic,
                                         remarks: "\(g.entries.count) 个源", typeName: "", year: g.year),
                                cardHeight: cardHeight)
                            .onTapGesture { pick = g }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("聚合搜索")
        .sheet(item: $pick) { g in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(g.name).font(.headline)
                    Spacer()
                    Button("关闭") { pick = nil }.keyboardShortcut(.cancelAction)
                }
                .padding(14)
                Divider()
                List(g.entries) { e in
                    Button {
                        pick = nil
                        Task { await store.openAggEntry(e) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.site.displayName).font(.system(size: 13, weight: .medium))
                                Text([e.vod.remarks, e.vod.year].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 420, height: min(CGFloat(g.entries.count) * 52 + 90, 480))
        }
    }
}

// MARK: - 站点视图

struct SiteView: View {
    @EnvironmentObject var store: AppStore
    let site: Site
    @AppStorage(SettingsKey.cardSize) private var cardSize = "normal"
    @AppStorage(SettingsKey.rowMode) private var rowMode = "grid"

    var vods: [Vod] { store.searchResults ?? (store.categoryVods.isEmpty ? store.home.list : store.categoryVods) }

    private var gridMin: CGFloat {
        switch cardSize {
        case "compact": return 118
        case "large": return 200
        default: return 150
        }
    }
    private var cardHeight: CGFloat {
        switch cardSize {
        case "compact": return 166
        case "large": return 282
        default: return 210
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.home.categories.isEmpty && store.searchResults == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.home.categories) { cat in
                            Button(cat.name) { Task { await store.select(category: cat) } }
                                .buttonStyle(.bordered)
                                .tint(store.selectedCategory?.id == cat.id ? .accentColor : .gray)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
            if let results = store.searchResults {
                Text("搜索「\(store.searchText)」：\(results.count) 条")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ScrollView(rowMode == "row" ? .horizontal : .vertical) {
                if rowMode == "row" {
                    LazyHGrid(rows: [GridItem(.fixed(cardHeight + 34), spacing: 14),
                                     GridItem(.fixed(cardHeight + 34), spacing: 14)], spacing: 14) {
                        ForEach(vods) { vod in
                            VodCard(vod: vod, cardHeight: cardHeight)
                                .onTapGesture { Task { await store.openDetail(vod) } }
                        }
                    }
                    .padding(16)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMin, maximum: gridMin + 42), spacing: 14)], spacing: 16) {
                        ForEach(vods) { vod in
                            VodCard(vod: vod, cardHeight: cardHeight)
                                .onTapGesture { Task { await store.openDetail(vod) } }
                        }
                    }
                    .padding(16)
                    if store.searchResults == nil && !vods.isEmpty {
                        Button("加载更多") { Task { await store.loadMore() } }
                            .buttonStyle(.bordered)
                            .padding(.bottom, 30)
                    }
                }
            }
        }
        .navigationTitle(site.name)
    }
}

// MARK: - 观看历史（侧栏点进来，海报墙）

struct HistoryView: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(SettingsKey.cardSize) private var cardSize = "normal"

    private var gridMin: CGFloat {
        switch cardSize {
        case "compact": return 120
        case "large": return 200
        default: return 152
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: gridMin), spacing: 16)],
                      alignment: .leading, spacing: 18) {
                ForEach(store.history) { h in
                    card(h)
                }
            }
            .padding(16)
        }
        .navigationTitle("观看历史")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("清空历史") { store.history.removeAll(); HistoryEntry.save([]) }
                    .disabled(store.history.isEmpty)
            }
        }
        .overlay {
            if store.history.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 38)).foregroundStyle(.secondary)
                    Text("还没有观看记录").foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 集名常被拼成「[16.1GB]xxx.mkv【S …】」，只保留能读的部分
    private func subtitle(_ h: HistoryEntry) -> String {
        var ep = h.epName
        if let r = ep.range(of: "【") { ep = String(ep[..<r.lowerBound]) }
        for ext in [".mp4", ".mkv", ".ts", ".m3u8"] where ep.lowercased().hasSuffix(ext) {
            ep = String(ep.dropLast(ext.count))
        }
        ep = ep.trimmingCharacters(in: .whitespaces)
        if ep.hasPrefix("[") { ep = "" }   // 纯文件名，没什么信息量
        let pct = h.duration > 0 ? "看到 \(Int(h.pos * 100 / max(h.duration, 1)))%" : ""
        return [ep, pct].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func card(_ h: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                AsyncImage(url: URL(string: h.pic)) { phase in
                    switch phase {
                    case .success(let img): img.resizable().aspectRatio(contentMode: .fill)
                    default:
                        Rectangle().fill(Color.gray.opacity(0.15))
                            .overlay(Image(systemName: "film").foregroundStyle(.secondary))
                    }
                }
                .frame(height: gridMin * 1.42)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .center) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.white.opacity(0.9))
                        .shadow(radius: 4)
                        .opacity(0.9)
                }

                if h.duration > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.25))
                            Capsule().fill(Color.accentColor)
                                .frame(width: g.size.width * min(max(h.pos / h.duration, 0), 1))
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
                }
            }

            Text(h.vodName).font(.callout).lineLimit(1)
            Text(subtitle(h)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { Task { await store.resume(h) } }
        .contextMenu {
            Button("继续播放") { Task { await store.resume(h) } }
            Button("删除这条记录") { store.removeHistory(h) }
        }
        .help(h.vodName + " · " + h.epName)
    }
}

struct VodCard: View {
    let vod: Vod
    var cardHeight: CGFloat = 210
    @AppStorage(SettingsKey.showRemarks) private var showRemarks = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: URL(string: vod.pic)) { phase in
                    switch phase {
                    case .success(let img): img.resizable().aspectRatio(contentMode: .fill)
                    default:
                        Rectangle().fill(Color.gray.opacity(0.15))
                            .overlay(Image(systemName: "film").foregroundStyle(.secondary))
                    }
                }
                .frame(height: cardHeight)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                if showRemarks && !vod.remarks.isEmpty {
                    Text(vod.remarks)
                        .font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        .padding(5)
                }
            }
            Text(vod.name).font(.callout).lineLimit(1)
        }
        .frame(width: cardHeight < 200 ? cardHeight * 0.72 : min(cardHeight * 0.72, 200))
        .contentShape(Rectangle())
    }
}

// MARK: - 详情 + 选集

struct DetailView: View {
    @EnvironmentObject var store: AppStore
    let vod: Vod
    @State private var flagIndex = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                AsyncImage(url: URL(string: vod.pic)) { img in
                    img.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Rectangle().fill(Color.gray.opacity(0.15))
                }
                .frame(width: 130, height: 185)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 6) {
                    Text(vod.name).font(.title2.bold())
                    if !vod.year.isEmpty || !vod.area.isEmpty || !vod.typeName.isEmpty {
                        Text([vod.year, vod.area, vod.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if !vod.remarks.isEmpty {
                        Text(vod.remarks)
                            .font(.caption2).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                    }
                    if !vod.director.isEmpty {
                        Text("导演：\(vod.director)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if !vod.actor.isEmpty {
                        Text("演员：\(vod.actor)").font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    ScrollView {
                        Text(vod.content.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxHeight: 80)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }

            if vod.playFrom.isEmpty {
                Text("没有可播放线路").foregroundStyle(.secondary)
            } else if vod.playFrom.count == 1 {
                HStack(spacing: 6) {
                    Text("线路").foregroundStyle(.secondary)
                    Text(vod.playFrom[0]).font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                    Spacer()
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(vod.playFrom.count) 条线路 · 左右滑动切换").font(.caption2).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(vod.playFrom.enumerated()), id: \.offset) { i, f in
                                Button { flagIndex = i } label: {
                                    Text(f)
                                        .font(.system(size: 12, weight: flagIndex == i ? .semibold : .regular))
                                        .foregroundStyle(flagIndex == i ? Color.accentColor : .primary)
                                        .padding(.horizontal, 11).padding(.vertical, 5)
                                        .background(flagIndex == i ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
                                        .overlay(Capsule().stroke(flagIndex == i ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            if !vod.playFrom.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if flagIndex >= vod.playURLs.count || vod.playURLs[flagIndex].isEmpty {
                            Text("这条线路没有解析出剧集，上面换个线路试试")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
                            if flagIndex < vod.playURLs.count {
                                ForEach(vod.playURLs[flagIndex]) { ep in
                                    Button(ep.name) {
                                        Task {
                                            await store.play(episode: ep, flag: vod.playFrom[flagIndex], vod: vod)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .lineLimit(1)
                                    .help("左键播放，右键选择内核或交给外部播放器")
                                    .contextMenu {
                                        Button("用 mpv 内核播放") {
                                            Task { await store.play(episode: ep, flag: vod.playFrom[flagIndex], vod: vod, engine: .mpv) }
                                        }
                                        Button("用系统内核播放") {
                                            Task { await store.play(episode: ep, flag: vod.playFrom[flagIndex], vod: vod, engine: .system) }
                                        }
                                        if !ExternalPlayer.installedList.isEmpty {
                                            Divider()
                                            ForEach(ExternalPlayer.installedList) { p in
                                                Button("用 \(p.name) 打开") {
                                                    Task { await store.openInExternalPlayer(p, episode: ep, flag: vod.playFrom[flagIndex], vod: vod) }
                                                }
                                            }
                                        }
                                        Divider()
                                        Button("复制播放地址") {
                                            Task { await store.copyPlayURL(episode: ep, flag: vod.playFrom[flagIndex], vod: vod) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 520)
        .alert("出错了", isPresented: .init(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            if let cloud = store.pendingCloud {
                Button("去登录\(cloud.name)网盘") {
                    store.errorMessage = nil
                    store.openCloudLogin = cloud
                }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .sheet(item: $store.openCloudLogin) { site in
            CloudLoginView(site: site).environmentObject(store)
        }
    }
}

// MARK: - 直播视图

struct LiveView: View {
    @EnvironmentObject var store: AppStore

    var groups: [String] {
        var seen = Set<String>()
        return store.liveChannels.map(\.group).filter { seen.insert($0).inserted }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(groups, id: \.self) { group in
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 8)], spacing: 8) {
                            ForEach(store.liveChannels.filter { $0.group == group }) { ch in
                                Button {
                                    store.playLive(ch)
                                } label: {
                                    HStack {
                                        Image(systemName: "play.tv")
                                        Text(ch.name).lineLimit(1)
                                        if ch.urls.count > 1 {
                                            Text("\(ch.urls.count)线").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    } header: {
                        Text(group).font(.headline)
                            .padding(.vertical, 4).padding(.horizontal, 8)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle(store.selectedLiveSource?.name ?? "直播")
    }
}

// MARK: - 源管理

struct SourceManagerView: View {
    @EnvironmentObject var store: AppStore
    @State private var newURL = ""
    @State private var showCloudLogin = false
    @Environment(\.dismiss) private var dismiss

    let presets: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配置源管理").font(.title2.bold())
            HStack {
                TextField("粘贴 TVBox 配置接口（json 链接）", text: $newURL)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { add() }
                Button("添加") { add() }
                    .disabled(newURL.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !store.sourceURLs.isEmpty {
                List {
                    ForEach(store.sourceURLs, id: \.self) { url in
                        HStack {
                            Text(url).font(.caption).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button(role: .destructive) {
                                store.removeSource(url)
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 140)
            }
            Text("快速添加：").font(.caption).foregroundStyle(.secondary)
            HStack {
                ForEach(presets, id: \.self) { p in
                    Button(p.components(separatedBy: "/").last ?? p) {
                        Task { await store.addSource(url: p) }
                    }
                    .buttonStyle(.bordered)
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("网盘登录").font(.callout.bold())
                    Text("夸克 / UC / 115 / 百度。网盘类站点不登录只能浏览，点开播不了。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("打开登录页") { showCloudLogin = true }
                    .buttonStyle(.borderedProminent)
            }
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .sheet(isPresented: $showCloudLogin) { CloudLoginView() }
    }

    func add() {
        let url = newURL
        newURL = ""
        Task { await store.addSource(url: url) }
    }
}