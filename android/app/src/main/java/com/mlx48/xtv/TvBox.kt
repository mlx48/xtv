package com.mlx48.xtv

import okhttp3.OkHttpClient
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

data class Site(
    val key: String,
    val name: String,
    val type: Int,
    val api: String,
    val ext: String?,
    val searchable: Boolean,
    val flag: Int,
) {
    val isSpider: Boolean get() = api.startsWith("csp_")
}

data class ParseLine(val name: String, val type: Int, val url: String)

data class Config(
    val source: String,
    val spider: String,
    val sites: List<Site>,
    val parses: List<ParseLine>,
)

data class Episode(val name: String, val url: String)

data class Vod(
    val id: String,
    val name: String,
    val pic: String,
    val remarks: String,
    val typeName: String,
    val content: String,
    val year: String,
    val area: String,
    val playFrom: List<String> = emptyList(),
    val playUrls: List<List<Episode>> = emptyList(),
)

data class Home(val classList: List<Pair<String, String>>, val list: List<Vod>, val page: Int, val pageCount: Int)

object TvBox {
    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()

    private const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    fun get(url: String, referer: String? = null): String {
        val b = Request.Builder().url(url).header("User-Agent", UA)
        if (referer != null) b.header("Referer", referer)
        http.newCall(b.build()).execute().use { r ->
            if (!r.isSuccessful) throw RuntimeException("HTTP ${r.code}")
            return r.body?.string() ?: ""
        }
    }

    fun getJSON(url: String): JSONObject = JSONObject(get(url))

    fun postJSON(url: String, body: String): JSONObject {
        val req = Request.Builder().url(url)
            .header("User-Agent", UA)
            .header("Content-Type", "application/json")
            .post(okhttp3.RequestBody.create("application/json".toMediaType(), body))
            .build()
        http.newCall(req).execute().use { r ->
            if (!r.isSuccessful) throw RuntimeException("HTTP ${r.code}")
            return JSONObject(r.body?.string() ?: "{}")
        }
    }

    /** 宽容解析配置：标准 JSON / base64 包装 / 前后带杂字符 */
    fun parseConfig(raw: String, source: String): Config {
        var s = raw.trim().removePrefix("\uFEFF")
        if (!s.startsWith("{") && !s.startsWith("[")) {
            val clean = s.replace("\n", "").replace("\r", "")
            val dec = try {
                android.util.Base64.decode(clean, android.util.Base64.DEFAULT).toString(Charsets.UTF_8)
            } catch (e: Exception) {
                ""
            }
            s = when {
                dec.startsWith("{") -> dec
                s.contains("{") && s.contains("}") -> s.substring(s.indexOf("{"), s.lastIndexOf("}") + 1)
                else -> s
            }
        }
        val obj = JSONObject(s)
        val sites = mutableListOf<Site>()
        val arr = obj.optJSONArray("sites") ?: JSONArray()
        for (i in 0 until arr.length()) {
            val m = arr.optJSONObject(i) ?: continue
            val key = m.optString("key")
            val api = m.optString("api")
            if (key.isEmpty() || api.isEmpty()) continue
            sites += Site(
                key = key,
                name = m.optString("name"),
                type = m.optInt("type", 3),
                api = api,
                ext = when (val e = m.opt("ext")) {
                    null, JSONObject.NULL -> null
                    is String -> e
                    else -> e.toString()
                },
                searchable = m.optBoolean("searchable", false),
                flag = m.optInt("playUrl", 0),
            )
        }
        val parses = mutableListOf<ParseLine>()
        val pa = obj.optJSONArray("parses") ?: JSONArray()
        for (i in 0 until pa.length()) {
            val m = pa.optJSONObject(i) ?: continue
            parses += ParseLine(m.optString("name"), m.optInt("type", 0), m.optString("url"))
        }
        if (sites.isEmpty()) throw RuntimeException("配置里没有可用站点")
        return Config(source, obj.optString("spider"), sites, parses)
    }

    // ---------- 站点请求（JSON 采集源） ----------

    private fun listUrl(site: Site, params: Map<String, String>): String {
        val q = params.entries.filter { it.value.isNotEmpty() }
            .joinToString("&") { "${it.key}=${java.net.URLEncoder.encode(it.value, "UTF-8")}" }
        val sep = if (site.api.contains("?")) "&" else "?"
        return site.api + sep + q
    }

    fun home(site: Site): Home {
        if (site.api == Remote.MARK) return Remote.home(site.key)
        if (site.isSpider) throw RuntimeException(JAR_HINT)
        return normalize(getJSON(site.api + (if (site.api.contains("?")) "&ac=list" else "?ac=list")))
    }

    const val JAR_HINT = "这是 jar 加密源，手机端跑不了 Java 爬虫。\n解决办法：在电脑上开 xtv（或 Docker/Windows 版），点「远程」填它的地址，就能用全部 jar 源。"

    private fun cfgOrThrow(): Config =
        Store.config ?: throw RuntimeException("站点配置丢了，回上一页重进")

    fun category(site: Site, cat: String, page: Int): Home {
        if (site.api == Remote.MARK) return Remote.list(site.key, cat, page)
        if (site.isSpider) throw RuntimeException(JAR_HINT)
        return normalize(getJSON(listUrl(site, mapOf("ac" to "detail", "t" to cat, "pg" to page.toString()))))
    }

    fun search(site: Site, wd: String): List<Vod> {
        if (site.api == Remote.MARK) return Remote.search(site.key, wd)
        if (site.isSpider) throw RuntimeException(JAR_HINT)
        val o = getJSON(listUrl(site, mapOf("ac" to "detail", "wd" to wd)))
        return vods(o)
    }

    fun detail(site: Site, id: String): Vod? {
        if (site.api == Remote.MARK) return Remote.detail(site.key, id)
        if (site.isSpider) throw RuntimeException(JAR_HINT)
        val o = getJSON(listUrl(site, mapOf("ac" to "detail", "ids" to id)))
        return vods(o).firstOrNull()
    }

    /** 解析播放地址：需要解析的走配置里的 JSON 解析接口 */
    fun playUrl(cfg: Config, site: Site, flag: String, epUrl: String): String {
        if (site.api == Remote.MARK) return Remote.play(site.key, flag, epUrl)
        if (site.isSpider) throw RuntimeException(JAR_HINT)
        if (site.flag != 1) return epUrl
        for (p in cfg.parses) {
            if (p.type != 1 || p.url.isEmpty()) continue
            try {
                val u = getJSON(p.url + epUrl).optString("url")
                if (u.startsWith("http")) return u
            } catch (_: Exception) {
            }
        }
        throw RuntimeException("这条线路需要解析，配置里没有可用的解析接口")
    }

    private fun normalize(o: JSONObject): Home {
        val cls = mutableListOf<Pair<String, String>>()
        val ca = o.optJSONArray("class")
        if (ca != null) {
            for (i in 0 until ca.length()) {
                val m = ca.optJSONObject(i) ?: continue
                val id = m.optString("type_id")
                if (id.isNotEmpty()) cls += id to m.optString("type_name", id)
            }
        }
        return Home(cls, vods(o), o.optInt("page", 1), o.optInt("pagecount", 1))
    }

    private fun vods(o: JSONObject): List<Vod> {
        val arr = o.optJSONArray("list") ?: return emptyList()
        val out = mutableListOf<Vod>()
        for (i in 0 until arr.length()) {
            val m = arr.optJSONObject(i) ?: continue
            val id = m.optString("vod_id")
            val name = m.optString("vod_name")
            if (id.isEmpty() || name.isEmpty()) continue
            var v = Vod(
                id = id, name = name,
                pic = m.optString("vod_pic"),
                remarks = m.optString("vod_remarks"),
                typeName = m.optString("type_name"),
                content = m.optString("vod_content").replace(Regex("<[^>]+>"), ""),
                year = m.optString("vod_year"),
                area = m.optString("vod_area"),
            )
            v = attachPlay(v, m.optString("vod_play_from"), m.optString("vod_play_url"))
            out += v
        }
        return out
    }

    private fun attachPlay(v: Vod, from: String, urls: String): Vod {
        if (from.isEmpty() || urls.isEmpty()) return v
        val sep = if (from.contains("$$$")) "$$$" else ","
        val flags = from.split(sep)
        val groups = urls.split(sep).map { g ->
            g.split("#").mapNotNull { seg ->
                val t = seg.trim()
                if (t.isEmpty()) return@mapNotNull null
                val i = t.indexOf('$')
                if (i >= 0) Episode(t.substring(0, i), t.substring(i + 1)) else Episode("播放", t)
            }
        }
        return v.copy(playFrom = flags, playUrls = groups)
    }
}
// ---------- 远程引擎返回的 JSON → 本地模型 ----------

fun JSONObject.toHome(): Home {
    val cls = mutableListOf<Pair<String, String>>()
    val ca = optJSONArray("class")
    if (ca != null) {
        for (i in 0 until ca.length()) {
            val m = ca.optJSONObject(i) ?: continue
            val id = m.optString("type_id", m.optString("id"))
            if (id.isNotEmpty()) cls += id to m.optString("type_name", m.optString("name", id))
        }
    }
    return Home(cls, toVods(), optInt("page", 1), optInt("pageCount", 1))
}

fun JSONObject.toVods(): List<Vod> {
    val arr = optJSONArray("list") ?: return emptyList()
    val out = mutableListOf<Vod>()
    for (i in 0 until arr.length()) {
        val m = arr.optJSONObject(i) ?: continue
        val id = m.optString("vod_id", m.optString("id"))
        val name = m.optString("vod_name", m.optString("name"))
        if (id.isEmpty() || name.isEmpty()) continue
        val from = m.optString("vod_play_from")
        val urls = m.optString("vod_play_url")
        val play = if (from.isNotEmpty() && urls.isNotEmpty()) splitPlay(from, urls) else
            (m.optJSONArray("playFrom")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList()) to
                (m.optJSONArray("playUrls")?.let { g ->
                    (0 until g.length()).map { gi ->
                        val ea = g.optJSONArray(gi) ?: return@map emptyList<Episode>()
                        (0 until ea.length()).map { ei ->
                            val e = ea.optJSONObject(ei) ?: JSONObject()
                            Episode(e.optString("name"), e.optString("url"))
                        }
                    }
                } ?: emptyList())
        out += Vod(
            id = id, name = name,
            pic = fixPic(m.optString("vod_pic", m.optString("pic"))),
            remarks = m.optString("vod_remarks", m.optString("remarks")),
            typeName = m.optString("type_name", m.optString("typeName")),
            content = m.optString("vod_content", m.optString("content")).replace(Regex("<[^>]+>"), ""),
            year = m.optString("vod_year", m.optString("year")),
            area = m.optString("vod_area", m.optString("area")),
            playFrom = play.first,
            playUrls = play.second,
        )
    }
    return out
}

/** 远程模式下服务端返回的是 /img?u=… 相对地址，得补上服务器前缀 */
fun fixPic(u: String): String = if (Remote.enabled()) Remote.fixUrl(u) else u

fun splitPlay(from: String, urls: String): Pair<List<String>, List<List<Episode>>> {
    if (from.isEmpty() || urls.isEmpty()) return emptyList<String>() to emptyList()
    val sep = if (from.contains("$$$")) "$$$" else ","
    val flags = from.split(sep)
    val groups = urls.split(sep).map { g ->
        g.split("#").mapNotNull { seg ->
            val t = seg.trim()
            if (t.isEmpty()) return@mapNotNull null
            val i = t.indexOf('$')
            if (i >= 0) Episode(t.substring(0, i), t.substring(i + 1)) else Episode("播放", t)
        }
    }
    return flags to groups
}
