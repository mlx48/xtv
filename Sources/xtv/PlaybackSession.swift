import Foundation

/// 播放会话：正在看哪部剧、哪条线路、第几集。
/// 播放窗口只认单集 URL，全集列表放在这里，选集面板和高亮都读它。
final class PlaybackSession {
    static let shared = PlaybackSession()

    private(set) var vod: Vod?
    private(set) var flag = ""
    private(set) var episodes: [Episode] = []
    private(set) var currentIndex = 0
    /// 切集令牌：旧集的异步结果回来时比对，别覆盖新集
    var generation = 0

    /// 用户点了某一集 → AppStore 取真实地址并换片
    var onSwitch: ((Int) -> Void)?
    /// 单次会话自己的换集器（Emby 等外部内嵌源用），优先于 onSwitch
    var switchHandler: ((Int) -> Void)?

    /// 选集面板统一走这里：谁开的会话谁负责换集
    func switchTo(_ i: Int) {
        guard i >= 0, i < episodes.count, i != currentIndex else { return }
        if let h = switchHandler { h(i) } else { onSwitch?(i) }
    }

    var vodName: String { vod?.name ?? "" }
    var hasEpisodes: Bool { episodes.count > 1 }
    var currentEpisode: Episode? {
        guard currentIndex >= 0, currentIndex < episodes.count else { return nil }
        return episodes[currentIndex]
    }

    func start(vod: Vod, flag: String, episodes: [Episode], index: Int) {
        self.switchHandler = nil
        self.vod = vod
        self.flag = flag
        self.episodes = episodes
        self.currentIndex = max(0, min(index, max(0, episodes.count - 1)))
        generation += 1
        notify()
    }

    func setIndex(_ i: Int) {
        guard i >= 0, i < episodes.count else { return }
        currentIndex = i
        generation += 1
        notify()
    }

    func clear() {
        switchHandler = nil
        vod = nil
        flag = ""
        episodes = []
        currentIndex = 0
        generation += 1
        notify()
    }

    /// 选集面板靠这条通知刷新高亮，别让它显示「正在播放」错位
    private func notify() {
        NotificationCenter.default.post(name: .xtvEpisodeChanged, object: nil)
    }
}