import Foundation
import Combine

// MARK: - 运行日志：把播放/搜索/加载的失败持久化下来，方便回查

struct LogEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let level: String        // error / warn / info
    let category: String     // 播放 / 搜索 / 加载 / 引擎
    let site: String
    let message: String
}

final class LogStore: ObservableObject {
    static let shared = LogStore()
    @Published private(set) var entries: [LogEntry] = []
    private let key = "xtv.logs"
    private let cap = 300

    private init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([LogEntry].self, from: d) {
            entries = list
        }
    }

    func log(_ level: String, _ category: String, _ site: String, _ message: String) {
        let e = LogEntry(id: UUID(), date: Date(), level: level, category: category,
                         site: site, message: String(message.prefix(400)))
        DispatchQueue.main.async {
            self.entries.insert(e, at: 0)
            if self.entries.count > self.cap { self.entries.removeLast(self.entries.count - self.cap) }
            if let d = try? JSONEncoder().encode(self.entries) {
                UserDefaults.standard.set(d, forKey: self.key)
            }
        }
    }

    func error(_ category: String, _ site: String, _ message: String) { log("error", category, site, message) }
    func warn(_ category: String, _ site: String, _ message: String) { log("warn", category, site, message) }
    func info(_ category: String, _ site: String, _ message: String) { log("info", category, site, message) }

    func clear() {
        entries = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    var errorCount: Int { entries.filter { $0.level == "error" }.count }
}