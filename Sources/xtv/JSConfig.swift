import Foundation
import JavaScriptCore

/// 配置源的三种形态：标准 JSON、JS 接口（脚本里吐出 config）、以及给特定宿主 App 定制的脚本
enum ConfigKind: String {
    case json = "JSON 配置"
    case js = "JS 接口"
    case hostSpecific = "需专用宿主"

    var label: String { rawValue }
}

/// JS 型配置源支持：用系统自带的 JavaScriptCore 跑脚本，把 config 对象取出来交给 TVConfig 解析。
/// 这样 JSON 源和 JS 源可以同时存在于一份配置源列表中，互不干扰。
enum JSConfigLoader {

    /// `.js.md5` 只是校验入口，真正的脚本在同名 `.js`；返回应抓取的地址
    static func resolve(_ url: String) -> String {
        let t = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasSuffix(".md5") { return String(t.dropLast(4)) }
        return t
    }

    /// 给 Dart/Flutter 宿主定制的脚本（cat 系）在普通 JSC 里跑不出东西，先认出来
    static func isHostSpecific(_ js: String) -> Bool {
        let marks = ["catServerFactory", "messageToDart", "catDartServerPort", "__FORWARD_WIDGET__"]
        return marks.contains { js.contains($0) }
    }

    /// 粗判类型：URL 后缀优先，其次看内容首字符
    static func kind(ofURL url: String, body: String) -> ConfigKind {
        let lower = url.lowercased()
        let head = body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)
        if lower.hasSuffix(".js") || lower.hasSuffix(".js.md5") { return .js }
        if head.hasPrefix("{") || head.hasPrefix("[") { return .json }
        if body.contains("function") || body.contains("var ") || body.contains("=>") { return .js }
        return .json
    }

    /// 在 JSC 里执行脚本，取出它产出的配置对象
    static func config(fromJS js: String, sourceURL: String) throws -> TVConfig {
        guard let ctx = JSContext() else {
            throw NSError(domain: "xtv", code: 20,
                          userInfo: [NSLocalizedDescriptionKey: "JavaScriptCore 初始化失败"])
        }
        var thrown: String?
        ctx.exceptionHandler = { _, ex in thrown = ex?.toString() ?? "脚本异常" }

        // 最小宿主垫片：只挡住最常见的 ReferenceError，不做真实网络
        ctx.evaluateScript("""
        var console = { log: function(){}, error: function(){}, warn: function(){}, info: function(){} };
        var module = { exports: {} };
        var exports = module.exports;
        var __xtv = {};
        """)

        ctx.evaluateScript(js, withSourceURL: URL(string: sourceURL))

        if let thrown {
            throw NSError(domain: "xtv", code: 21,
                          userInfo: [NSLocalizedDescriptionKey: "JS 执行失败：\(thrown.prefix(160))"])
        }

        // 依次尝试：全局 config → module.exports → 脚本求值结果
        var candidates: [JSValue] = []
        if let v = ctx.objectForKeyedSubscript("config"), !v.isUndefined, !v.isNull { candidates.append(v) }
        if let m = ctx.objectForKeyedSubscript("module")?.objectForKeyedSubscript("exports"),
           !m.isUndefined, !m.isNull { candidates.append(m) }
        if let r = ctx.evaluateScript("typeof __xtvConfig === 'object' ? __xtvConfig : undefined"),
           !r.isUndefined, !r.isNull { candidates.append(r) }

        let json = ctx.objectForKeyedSubscript("JSON")
        for c in candidates {
            if c.isObject, let s = json?.invokeMethod("stringify", withArguments: [c])?.toString(),
               s.hasPrefix("{"), let data = s.data(using: .utf8) {
                if var cfg = try? TVConfig.parse(data: data, sourceURL: sourceURL) {
                    if cfg.sites.isEmpty { continue }
                    cfg.sourceURL = sourceURL
                    return cfg
                }
            }
        }
        throw NSError(domain: "xtv", code: 22, userInfo: [
            NSLocalizedDescriptionKey: "这个 JS 接口没有吐出可用的 config（可能依赖它自己的宿主环境）"
        ])
    }
}