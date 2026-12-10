package com.mlx48.xtv

import org.json.JSONObject

data class DmItem(
    val time: Float,
    val mode: Int,
    val color: Int,
    val text: String,
    var lane: Int = -1,
    var x: Float = 0f,
    var y: Float = 0f,
    var width: Float = 0f,
    var speed: Float = 0f,
    var born: Float = 0f,
    var dead: Boolean = false,
)

/** 弹幕：自己配的 danmu_api 地址，按「片名 + 集名」匹配，不内置任何公共实例 */
object DanmakuClient {
    private const val UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120 Mobile"

    fun fetch(base: String, name: String, episode: String): List<DmItem> {
        if (base.isBlank()) throw RuntimeException("还没配弹幕接口（设置里填自己的 danmu_api 地址）")
        val fileName = if (episode.isBlank()) name else "$name $episode"
        val body = JSONObject().put("fileName", fileName).toString()
        val resp = TvBox.postJSON(base.trimEnd('/') + "/api/v2/match", body)
        if (!resp.optBoolean("isMatched")) return emptyList()
        val matches = resp.optJSONArray("matches") ?: return emptyList()
        val want = episodeNumber(episode)
        var eid = 0
        for (i in 0 until matches.length()) {
            val m = matches.optJSONObject(i) ?: continue
            if (want == 0 || episodeNumber(m.optString("episodeTitle")) == want) {
                eid = m.optInt("episodeId")
                break
            }
        }
        if (eid == 0) return emptyList()
        val xml = TvBox.get(base.trimEnd('/') + "/api/v2/comment/$eid?format=xml")
        return parseXml(xml)
    }

    private fun episodeNumber(s: String): Int {
        val d = s.filter { it.isDigit() }
        return d.toIntOrNull()?.takeIf { it <= 9999 } ?: 0
    }

    private fun parseXml(xml: String): List<DmItem> {
        val out = mutableListOf<DmItem>()
        val re = Regex("<d p=\"([^\"]+)\"[^>]*>([\\s\\S]*?)</d>")
        for (m in re.findAll(xml)) {
            val p = m.groupValues[1].split(",")
            val text = decode(m.groupValues[2])
            if (text.isBlank()) continue
            out += DmItem(
                time = p.getOrNull(0)?.toFloatOrNull() ?: 0f,
                mode = p.getOrNull(1)?.toIntOrNull() ?: 1,
                color = p.getOrNull(3)?.toIntOrNull() ?: 0xffffff,
                text = text,
            )
        }
        out.sortBy { it.time }
        return out
    }

    private fun decode(s: String): String = s
        .replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"")
        .replace("&#39;", "'").replace("&amp;", "&").trim()
}