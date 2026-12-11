import SwiftUI

/// 弹幕搜索：自动匹配没中或想换弹幕库条目时，自己搜、自己选
struct DanmakuSearchView: View {
    var onClose: (() -> Void)? = nil

    @State private var keyword: String = PlayerWindow.shared.playingTitle
    @State private var animes: [DanmakuAnime] = []
    @State private var groups: [DanmakuEpisodeGroup] = []
    @State private var picked: String?
    @State private var busy = false
    @State private var message = ""

    private var api: String {
        let c = (UserDefaults.standard.string(forKey: SettingsKey.danmakuAPI) ?? "")
            .trimmingCharacters(in: .whitespaces)
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("弹幕搜索").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    }.buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                TextField("片名 / 番名", text: $keyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { search() }
                Button(busy ? "搜索中…" : "搜索") { search() }
                    .disabled(busy || api.isEmpty || keyword.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if api.isEmpty {
                Text("还没配弹幕接口：设置 → 弹幕 API 里填自己的地址")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if !message.isEmpty {
                Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let p = picked {
                        HStack(spacing: 6) {
                            Button { picked = nil; groups = [] } label: {
                                Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                            }.buttonStyle(.plain)
                            Text(p).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        ForEach(groups, id: \.animeTitle) { g in
                            ForEach(g.episodes ?? []) { ep in
                                Button { apply(ep) } label: {
                                    row(ep.episodeTitle, icon: "text.bubble")
                                }.buttonStyle(.plain)
                            }
                        }
                        if groups.isEmpty && !busy {
                            Text("这个条目没有集").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(animes) { a in
                            Button { loadEpisodes(a.animeTitle) } label: {
                                row(a.animeTitle, icon: "chevron.right")
                            }.buttonStyle(.plain)
                        }
                        if animes.isEmpty && !busy && message.isEmpty {
                            Text("搜一下片名，选条目再选集").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 4)
            Image(systemName: icon).font(.system(size: 9))
        }
        .foregroundStyle(.primary)
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }

    private func search() {
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        busy = true; message = ""; animes = []; groups = []; picked = nil
        Task {
            do {
                let list = try await DanmakuClient.searchAnime(base: api, keyword: kw)
                await MainActor.run {
                    animes = list
                    busy = false
                    if list.isEmpty { message = "弹幕库没有这个片名" }
                }
            } catch {
                await MainActor.run {
                    busy = false
                    message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    private func loadEpisodes(_ title: String) {
        picked = title; busy = true; message = ""
        Task {
            do {
                let g = try await DanmakuClient.searchEpisodes(base: api, animeTitle: title)
                await MainActor.run { groups = g; busy = false }
            } catch {
                await MainActor.run {
                    busy = false
                    message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    private func apply(_ ep: DanmakuEpisode) {
        PlayerWindow.shared.applyManualDanmaku(episodeId: ep.episodeId, episodeTitle: ep.episodeTitle)
        message = "已加载：\(ep.episodeTitle)"
    }
}