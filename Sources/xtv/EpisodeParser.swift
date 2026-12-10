import Foundation

/// 从「第01集」「S02E07」「EP03」「第一集」「Love 2020 E03」这类串里取出季号与集号。
/// 认不出来返回 nil——调用方据此跳过集数校验，或者干脆放弃这次匹配。
struct EpisodeTag: Equatable {
    var season: Int?
    var number: Int?
}

enum EpisodeParser {
    /// 合集/区间不当作单集（第01-05集、01~05），返回 nil 让调用方别做集数校验
    private static let rangePattern = #"第?\s*\d{1,4}\s*[-~—–至到]\s*\d{1,4}\s*[集话期]"#

    static func parse(_ raw: String) -> EpisodeTag? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if matches(s, rangePattern) { return nil }

        var tag = EpisodeTag(season: nil, number: nil)

        // 1) SxxEyy 最明确，优先
        if let m = captures(s, #"[Ss](\d{1,2})\s*[._\-\s]?\s*[Ee](\d{1,4})"#), m.count == 2 {
            tag.season = Int(m[0])
            tag.number = Int(m[1])
        }
        // 2) 第N集 / 第N话 / 第N期（阿拉伯数字）
        if tag.number == nil,
           let m = captures(s, #"第\s*0*(\d{1,4})\s*[集话期回]"#),
           let v = m.first.flatMap(Int.init) {
            tag.number = v
        }
        // 3) 第X集（中文数字，支持到九十九）
        if tag.number == nil,
           let m = captures(s, #"第\s*([一二三四五六七八九十两零]{1,3})\s*[集话期回]"#),
           let v = m.first.flatMap(cnNumber) {
            tag.number = v
        }
        // 4) EP03 / E03：前面不能是字母、后面不能紧跟数字，
        //    否则 "Zoe 2"、"Love 2020" 会被误判成集号
        if tag.number == nil,
           let m = captures(s, #"(?<![A-Za-z0-9])[Ee][Pp]?[\s._\-]?0*(\d{1,3})(?![0-9])"#),
           let v = m.first.flatMap(Int.init) {
            tag.number = v
        }
        // 5) 纯数字（有些源直接给 "01"）
        if tag.number == nil,
           let m = captures(s, #"^\s*0*(\d{1,4})\s*$"#),
           let v = m.first.flatMap(Int.init) {
            tag.number = v
        }

        // 季号：第二季 / 第2季 / Season 2
        if tag.season == nil {
            if let m = captures(s, #"第\s*([0-9一二三四五六七八九十两]{1,3})\s*季"#), let raw = m.first {
                tag.season = Int(raw) ?? cnNumber(raw)
            } else if let m = captures(s, #"(?i)season\s*0*(\d{1,2})"#) {
                tag.season = m.first.flatMap(Int.init)
            }
        }

        if tag.number == nil && tag.season == nil { return nil }
        return tag
    }

    /// 从片名里捞季号（「庆余年第二季」），调用方把它拼进 S02E01
    static func season(in title: String) -> Int? {
        parse(title)?.season
    }

    // MARK: - 正则小工具

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        return re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    private static func captures(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        guard m.numberOfRanges > 1 else { return [] }
        return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
    }

    private static func cnNumber(_ s: String) -> Int? {
        let map: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3,
                                     "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0
        for ch in s {
            if ch == "十" {
                total = total == 0 ? 10 : total * 10
            } else if let v = map[ch] {
                total += v
            } else {
                return nil
            }
        }
        return total == 0 ? nil : total
    }
}