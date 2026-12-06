import Foundation

/// 与本地 Java 解析引擎 xtvd 通信（跑 TVBox jar spider）
final class Sidecar {
    static let shared = Sidecar()
    let port = 8765
    var baseURL: String { "http://127.0.0.1:\(port)" }
    private var process: Process?

    var isRunning: Bool { process?.isRunning ?? false }

    /// 定位 sidecar 目录：bundle 内 > 环境变量 > 项目目录
    func sidecarHome() -> String? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/sidecar").path,
            ProcessInfo.processInfo.environment["XTVD_HOME"],
            "/Users/malixi/Desktop/tvbox/xtv/sidecar"
        ].compactMap { $0 }
        for c in candidates {
            if FileManager.default.fileExists(atPath: c + "/xtvd.jar") { return c }
        }
        return nil
    }

    func javaPath() -> String? {
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/jre/bin/java").path,
            "/opt/homebrew/opt/openjdk@17/bin/java",
            "/usr/local/opt/openjdk@17/bin/java",
            "/usr/bin/java"
        ]
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) { return c }
        return nil
    }

    func start() async throws {
        if await health() { return }
        guard let home = sidecarHome() else {
            throw NSError(domain: "xtv", code: 10, userInfo: [NSLocalizedDescriptionKey: "找不到解析引擎（sidecar/xtvd.jar），请先运行 sidecar/build.sh"])
        }
        guard let java = javaPath() else {
            throw NSError(domain: "xtv", code: 11, userInfo: [NSLocalizedDescriptionKey: "未找到 Java 运行环境"])
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: java)
        // -Xverify:none：guard 包由 enjarify 反编译而来，含可跳过的字节码校验告警
        p.arguments = ["-Xverify:none", "-Xmx1g", "-Dfile.encoding=UTF-8",
                       "-cp", "\(home)/xtvd.jar:\(home)/lib/*", "xtvd.Main", String(port)]
        p.currentDirectoryURL = URL(fileURLWithPath: home)
        let logURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("xtvd.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: logURL)
        p.standardOutput = handle
        p.standardError = handle
        try p.run()
        process = p
        // 等待就绪
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if await health() { return }
        }
        throw NSError(domain: "xtv", code: 12, userInfo: [NSLocalizedDescriptionKey: "解析引擎启动失败，日志：\(logURL.path)"])
    }

    /// 重启引擎：杀掉旧进程再拉起（设置面板用）
    func restart() async throws {
        process?.terminate()
        process = nil
        try? await Task.sleep(nanoseconds: 600_000_000)
        try await start()
    }

    func health() async -> Bool {
        guard let u = URL(string: baseURL + "/health") else { return false }
        do {
            let (_, resp) = try await Net.session(timeout: 2).data(from: u)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch { return false }
    }

    /// 加载 spider jar（dex 自动转 jar）
    func loadSpider(_ url: String) async throws {
        _ = try await call(path: "/load", body: ["spider": url], timeout: 120)
    }

    /// 调用 spider 方法，返回 TVBox 标准 JSON
    func invoke(site: Site, spiderURL: String, method: String, args: [String: Any], timeout: TimeInterval = 90) async throws -> [String: Any] {
        var siteDict: [String: Any] = ["key": site.key, "api": site.api]
        if let ext = site.ext { siteDict["ext"] = ext }
        let body: [String: Any] = ["spider": spiderURL, "site": siteDict, "method": method, "args": args]
        let resp = try await call(path: "/call", body: body, timeout: timeout)
        guard let ok = resp["ok"] as? Bool, ok, let dataStr = resp["data"] as? String else {
            let msg = (resp["error"] as? String) ?? "解析引擎返回异常"
            throw NSError(domain: "xtv", code: 13, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        // spider 返回的是 JSON 字符串
        if let data = dataStr.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        throw NSError(domain: "xtv", code: 14, userInfo: [NSLocalizedDescriptionKey: "爬虫返回内容无法解析：\(dataStr.prefix(200))"])
    }

    /// 写入爬虫的 SharedPreferences（网盘 Cookie 等）
    func setPref(key: String, value: String, prefName: String = "NewWexFnw_preferences") async throws {
        _ = try await call(path: "/prefs", body: ["name": prefName, "key": key, "value": value], timeout: 20)
    }

    /// 读取爬虫当前持有的键值，用于确认 Cookie 是否已生效
    func dumpPrefs(prefName: String = "NewWexFnw_preferences") async -> [String: String] {
        guard let u = URL(string: baseURL + "/prefs?name=" + prefName) else { return [:] }
        guard let (data, _) = try? await Net.session(timeout: 8).data(from: u),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = obj["data"] as? [String: String] else { return [:] }
        return d
    }

    private func call(path: String, body: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {        guard let u = URL(string: baseURL + path) else {
            throw NSError(domain: "xtv", code: 15, userInfo: [NSLocalizedDescriptionKey: "内部错误"])
        }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await Net.session(timeout: timeout).data(for: req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "xtv", code: 16, userInfo: [NSLocalizedDescriptionKey: "引擎响应异常"])
        }
        if let ok = obj["ok"] as? Bool, !ok {
            throw NSError(domain: "xtv", code: 17, userInfo: [NSLocalizedDescriptionKey: (obj["error"] as? String) ?? "引擎错误"])
        }
        return obj
    }
}