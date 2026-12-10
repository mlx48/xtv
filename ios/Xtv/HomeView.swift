import SwiftUI

struct HomeView: View {
    @ObservedObject var store = Store.shared
    @State private var showSources = false
    @State private var searchText = ""
    @State private var searchHits: [Vod] = []
    @State private var searchSite: Site?

    var body: some View {
        NavigationStack {
            List {
                if store.sources.isEmpty {
                    Section {
                        Text("还没有源：点右上角「＋」粘贴你自己的 TVBox 配置地址。\n本 App 不内置任何影视源。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(store.configs, id: \.source) { cfg in
                    Section(cfg.source) {
                        ForEach(cfg.sites) { s in
                            NavigationLink {
                                SiteView(site: s, cfg: cfg)
                            } label: {
                                HStack {
                                    Text(s.name)
                                    Spacer()
                                    if s.isSpider {
                                        Text("jar").font(.caption2)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Color.orange.opacity(0.25))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("xtv")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSources = true } label: { Image(systemName: "plus.circle") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .overlay {
                if store.loading { ProgressView() }
            }
            .sheet(isPresented: $showSources) { SourcesView(store: store) }
            .refreshable { store.reload() }
            .task { if store.configs.isEmpty { store.reload() } }
        }
    }
}

struct SourcesView: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var dmInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("配置源（TVBox JSON）") {
                    ForEach(store.sources, id: \.self) { s in
                        Text(s).font(.footnote).lineLimit(2)
                    }
                    .onDelete { idx in
                        store.sources.remove(atOffsets: idx)
                        store.reload()
                    }
                    TextField("https://…/config.json", text: $input)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("添加并加载") {
                        let v = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !v.isEmpty else { return }
                        if !store.sources.contains(v) { store.sources.append(v) }
                        input = ""
                        store.reload()
                    }
                }
                Section("弹幕 API（danmu_api 兼容）") {
                    TextField("https://…（留空即关闭弹幕）", text: $dmInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("保存") { store.danmakuBase = dmInput; dismiss() }
                }
                Section {
                    Text("本 App 不内置任何影视源与弹幕服务，全部由你自己添加。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .onAppear { dmInput = store.danmakuBase }
        }
    }
}