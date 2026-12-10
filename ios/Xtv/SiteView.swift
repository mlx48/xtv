import SwiftUI

/// 站点内容页：分类 chips + 自适应海报网格 + 搜索（触屏优先：点按区域足够大、支持滑动加载更多）
struct SiteView: View {
    let site: Site
    let cfg: TVConfig
    @State private var classes: [(id: String, name: String)] = []
    @State private var current = ""
    @State private var vods: [Vod] = []
    @State private var page = 1
    @State private var pageCount = 1
    @State private var loading = false
    @State private var err: String?
    @State private var wd = ""

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: 104), spacing: 10)]
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(classes, id: \.id) { c in
                            Text(c.name)
                                .font(.footnote)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(current == c.id ? Color.accentColor : Color.white.opacity(0.08))
                                .clipShape(Capsule())
                                .onTapGesture { select(c.id) }
                        }
                    }
                    .padding(.horizontal)
                }

                if let err { Text(err).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(vods) { v in
                        NavigationLink {
                            DetailView(site: site, cfg: cfg, vod: v)
                        } label: {
                            VodCell(v: v)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)

                if page < pageCount {
                    ProgressView().frame(maxWidth: .infinity).padding()
                        .onAppear { loadMore() }
                }
            }
        }
        .searchable(text: $wd, prompt: "搜片名")
        .onSubmit(of: .search) { doSearch() }
        .navigationTitle(site.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if vods.isEmpty { await first() } }
    }

    private func first() async {
        loading = true
        defer { loading = false }
        do {
            let h = try await TvBox.home(site)
            classes = h.classes
            vods = h.list
            page = h.page; pageCount = h.pageCount
            if current.isEmpty, let c = h.classes.first { current = c.id }
        } catch { err = error.localizedDescription }
    }

    private func select(_ id: String) {
        current = id
        vods = []
        page = 1
        Task {
            loading = true
            defer { loading = false }
            do {
                let h = try await TvBox.category(site, cat: id, page: 1)
                vods = h.list; page = h.page; pageCount = h.pageCount
            } catch { err = error.localizedDescription }
        }
    }

    private func loadMore() {
        guard !loading, page < pageCount else { return }
        let next = page + 1
        Task {
            loading = true
            defer { loading = false }
            if let h = try? await TvBox.category(site, cat: current, page: next) {
                vods += h.list; page = h.page; pageCount = h.pageCount
            }
        }
    }

    private func doSearch() {
        guard !wd.isEmpty else { return }
        Task {
            loading = true
            defer { loading = false }
            do {
                vods = try await TvBox.search(site, wd: wd)
                page = 1; pageCount = 1
            } catch { err = error.localizedDescription }
        }
    }
}

struct VodCell: View {
    let v: Vod
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AsyncImage(url: URL(string: v.pic)) { img in
                img.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(Color.white.opacity(0.08))
            }
            .frame(height: 148)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                if !v.remarks.isEmpty {
                    Text(v.remarks).font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.6))
                        .clipShape(Capsule())
                        .padding(4)
                }
            }
            Text(v.name).font(.footnote).lineLimit(1)
        }
    }
}