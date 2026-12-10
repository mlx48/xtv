import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// 与本地 Java 解析引擎 xtvd 通信（跑 TVBox jar spider）
final class Sidecar {
    static let shared = Sidecar()
    let port = 8765
    var baseURL: String { "http://127.0.0.1:\(port)" }
    private var process: Process?

    var isRunning: Bool { process?.isRunning ?? false }

    /// 定位 sidecar 目录：环境变量 > bundle 内 > 可执行文件附近 > 用户目录。
    /// 不再写死开发机的绝对路径，换机器、换用户都能跑。
    func sidecarHome() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["XTVD_HOME"], !env.isEmpty {
            candidates.append((env as NSString).expandingTildeInPath)
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/sidecar").path)
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("sidecar").path)
        }
        // 开发态：从可执行文件往上找最多 6 层，命中含 sidecar/xtvd.jar 的目录
        if let exe = Bundle.main.executableURL {
            var dir = exe.deletingLastPathComponent()
            for _ in 0..<6 {
                candidates.append(dir.appendingPathComponent("sidecar").path)
                dir = dir.deletingLastPathComponent()
            }
        }
        candidates.append(fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/xtv/sidecar").path)
        for c in candidates where fm.fileExists(atPath: c + "/xtvd.jar") { return c }
        return nil
    }

    /// 定位 java：环境变量 > bundle 内置 JRE > 常见安装位置
    func javaPath() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["XTVD_JAVA"], !env.isEmpty {
            candidates.append((env as NSString).expandingTildeInPath)
        }
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/jre/bin/java").path)
        if let jh = ProcessInfo.processInfo.environment["JAVA_HOME"], !jh.isEmpty {
            candidates.append(jh + "/bin/java")
        }
        candidates += [
            "/opt/homebrew/opt/openjdk@17/bin/java",
            "/usr/local/opt/openjdk@17/bin/java",
            "/usr/bin/java"
        ]
        let jvmDir = "/Library/Java/JavaVirtualMachines"
        if let list = try? fm.contentsOfDirectory(atPath: jvmDir) {
            for d in list.sorted() { candidates.append("\(jvmDir)/\(d)/Contents/Home/bin/java") }
        }
        for c in candidates where fm.isExecutableFile(atPath: c) { return c }
        return nil
    }

    /// 端口是否空闲（用来提前区分「端口被占」和「引擎没起来」）
    private func portFree() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { return true }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return rc == 0
    }

    func start() async throws {
        if await health() { return }
        guard portFree() else {
            throw NSError(domain: "xtv", code: 18, userInfo: [NSLocalizedDescriptionKey:
                "端口 \(port) 已被其它程序占用（另一个 xtv 或残留的 xtvd）。\n可执行：lsof -ti :\(port) | xargs kill -9"])
        }
        guard let home = sidecarHome() else {
            throw NSError(domain: "xtv", code: 10, userInfo: [NSLocalizedDescriptionKey:
                "找不到解析引擎（sidecar/xtvd.jar）。打包后应位于 App 内 Resources/sidecar；开发态可用环境变量 XTVD_HOME 指定。"])
        }
        guard let java = javaPath() else {
            throw NSError(domain: "xtv", code: 11, userInfo: [NSLocalizedDescriptionKey:
                "未找到 Java 17 运行环境。可设置环境变量 XTVD_JAVA 指向 java 可执行文件。"])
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

        // 轮询就绪：进程一退出就立刻报错，不用干等
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if await health() { return }
            if let proc = process, !proc.isRunning {
                throw NSError(domain: "xtv", code: 20, userInfo: [NSLocalizedDescriptionKey:
                    "解析引擎启动即退出（退出码 \(proc.terminationStatus)）：\n\(Self.tailLog(logURL, 600))"])
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        throw NSError(domain: "xtv", code: 12, userInfo: [NSLocalizedDescriptionKey:
            "解析引擎启动超时（20s）。日志：\(logURL.path)\n\(Self.tailLog(logURL, 600))"])
    }

    /// 退出 App 时收掉 java 引擎（否则下次启动端口 8765 被占）
    func stop() {
        if let p = process, p.isRunning {
            let pid = p.processIdentifier
            p.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
            }
        }
        process = nil
    }

    /// 重启引擎：杀掉旧进程 → 等端口真正释放 → 重新拉起（设置面板用）
    func restart() async throws {
        if let p = process, p.isRunning { p.terminate() }
        process = nil
        // 之前固定 sleep 600ms，端口没释放就重连会失败；改成轮询端口
        for _ in 0..<40 {
            if portFree() { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard portFree() else {
            throw NSError(domain: "xtv", code: 19, userInfo: [NSLocalizedDescriptionKey:
                "旧引擎没退出，端口 \(port) 仍被占用。可执行：lsof -ti :\(port) | xargs kill -9"])
        }
        try await start()
    }

    func health() async -> Bool {
        guard let u = URL(string: baseURL + "/health") else { return false }
        do {
            let (_, resp) = try await Net.session(timeout: 2).data(from: u)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch { return false }
    }

    /// 读日志尾部，报错时直接带上下文
    private static func tailLog(_ url: URL, _ limit: Int) -> String {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "（日志为空）" }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "（日志为空）" }
        return String(t.suffix(limit))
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

    private func call(path: String, body: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        guard let u = URL(string: baseURL + path) else {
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