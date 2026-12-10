import SwiftUI

@main
struct XtvApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.dark)
        }
    }
}

/// 全局状态：源列表、当前站点、站点配置（与 macOS / 安卓版保持一致的最小集合）
final class Store: ObservableObject {
    static let shared = Store()

    @Published var sources: [String] {
        didSet { UserDefaults.standard.set(sources, forKey: "xtv.sources") }
    }
    @Published var danmakuBase: String {
        didSet { UserDefaults.standard.set(danmakuBase, forKey: "xtv.dmBase") }
    }
    @Published var configs: [TVConfig] = []
    @Published var sites: [Site] = []
    @Published var loading = false
    @Published var errorText: String?

    init() {
        sources = UserDefaults.standard.stringArray(forKey: "xtv.sources") ?? []
        danmakuBase = UserDefaults.standard.string(forKey: "xtv.dmBase") ?? ""
    }

    func reload() {
        guard !sources.isEmpty else { sites = []; return }
        loading = true
        errorText = nil
        Task {
            var all: [Site] = []
            var cfgs: [TVConfig] = []
            for url in sources {
                do {
                    let cfg = try await Net.config(url)
                    cfgs.append(cfg)
                    all.append(contentsOf: cfg.sites)
                } catch {
                    errorText = "源加载失败：\(url)\n\(error.localizedDescription)"
                }
            }
            let merged = all
            let cfgList = cfgs
            await MainActor.run {
                self.configs = cfgList
                self.sites = merged
                self.loading = false
            }
        }
    }
}