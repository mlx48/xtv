import AppKit
import AetherEngine

// MARK: - AetherEngine 内核（原生 Dolby Vision Profile 7 FEL 双层 / Atmos）
// 引擎实例全生命周期复用，每次播放只 load(url:)，不重建。

@MainActor
final class AetherKit {
    static let shared = AetherKit()
    let engine: AetherEngine?
    let view: AetherPlayerView

    private init() {
        view = AetherPlayerView()
        do {
            let e = try AetherEngine()
            e.bind(view: view)
            engine = e
            LogStore.shared.info("引擎", "AetherEngine", "已就绪（双层杜比 trait 已开启）")
        } catch {
            engine = nil
            LogStore.shared.error("引擎", "AetherEngine", "初始化失败：\(error)")
        }
    }

    static var available: Bool { shared.engine != nil }

    /// 当前动态范围（用于状态栏显示是否真的点亮了杜比视界）
    var formatText: String {
        guard let e = engine else { return "—" }
        return String(describing: e.videoFormat)
    }

    func load(url: URL, headers: [String: String], startAt: Double) async throws {
        guard let e = engine else {
            throw NSError(domain: "xtv.aether", code: 1, userInfo: [NSLocalizedDescriptionKey: "AetherEngine 未初始化"])
        }
        var opts = LoadOptions()
        var h = headers
        if h["User-Agent"] == nil { h["User-Agent"] = Net.ua }
        opts.httpHeaders = h
        // 双层杜比：Profile 7 FEL 走完整合成（软件宿主路线），同时保留曲线折叠兜底
        opts.preferDualLayerDolbyVision = true
        opts.foldsDolbyVisionFEL = true
        _ = try await e.load(url: url, startPosition: startAt > 1 ? startAt : nil, options: opts)
        e.play()
    }

    func stop() { engine?.stop() }
    func pause() { engine?.pause() }
}