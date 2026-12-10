import SwiftUI

/// 详情页：线路切换 + 选集网格（触屏：每格最小 44pt 点击高度）
struct DetailView: View {
    let site: Site
    let cfg: TVConfig
    let vod: Vod

    @State private var flag = 0
    @State private var detail: Vod?
    @State private var err: String?

    private var v: Vod { detail ?? vod }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    AsyncImage(url: URL(string: v.pic)) { img in
                        img.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Rectangle().fill(Color.white.opacity(0.08))
                    }
                    .frame(width: 110, height: 156)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(v.name).font(.headline)
                        Text([v.year, v.area, v.typeName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                        if !v.remarks.isEmpty {
                            Text(v.remarks).font(.caption2)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white.opacity(0.1)).clipShape(Capsule())
                        }
                    }
                    Spacer()
                }

                if let err { Text(err).font(.footnote).foregroundStyle(.orange) }

                if v.playFrom.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(v.playFrom.enumerated()), id: \.offset) { i, name in
                                Text(name)
                                    .font(.footnote)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(flag == i ? Color.accentColor : Color.white.opacity(0.08))
                                    .clipShape(Capsule())
                                    .onTapGesture { flag = i }
                            }
                        }
                    }
                }

                let eps = flag < v.playUrls.count ? v.playUrls[flag] : []
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                    ForEach(eps) { ep in
                        NavigationLink {
                            PlayerView(site: site, cfg: cfg, vod: v, episode: ep)
                        } label: {
                            Text(ep.name)
                                .font(.footnote)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !v.content.isEmpty {
                    Text(v.content).font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
                }
            }
            .padding()
        }
        .navigationTitle(v.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let d = try? await TvBox.detail(site, id: vod.id) { detail = d }
        }
    }
}