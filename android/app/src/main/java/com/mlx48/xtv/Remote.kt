package com.mlx48.xtv

import org.json.JSONObject

/**
 * 远程引擎模式：把桌面端 / Docker / Windows 版当后端用。
 * 手机跑不了 jar 爬虫，但只要家里那台机器开着 xtv（或 Docker 容器），
 * 手机上填它的地址就能用全部的 jar 源，且播放走服务端代理（自动补 Referer/UA）。
 */
object Remote {
    private fun base(): String = Store.remote(XtvApp.appContext).trimEnd('/')

    fun enabled(): Boolean = base().isNotEmpty()

    private fun getJSON(path: String): JSONObject = TvBox.getJSON(base() + path)

    fun sites(): List<Site> {
        val o = getJSON("/api/state")
        val arr = o.optJSONArray("sites") ?: return emptyList()
        val out = mutableListOf<Site>()
        for (i in 0 until arr.length()) {
            val m = arr.optJSONObject(i) ?: continue
            val key = m.optString("key")
            if (key.isEmpty()) continue
            out += Site(
                key = key,
                name = m.optString("name", key) + if (m.optBoolean("spider")) " ·jar" else "",
                type = 0,
                api = MARK,
                ext = null,
                searchable = m.optBoolean("searchable", false),
                flag = 0,
            )
        }
        return out
    }

    fun home(siteKey: String): Home =
        (getJSON("/api/home?site=${enc(siteKey)}").optJSONObject("data") ?: JSONObject()).toHome()

    fun list(siteKey: String, cat: String, page: Int): Home {
        val o = getJSON("/api/list?site=${enc(siteKey)}&cat=${enc(cat)}&page=$page")
        val d = o.optJSONObject("data")
        if (d != null) return d.toHome()
        return Home(emptyList(), o.optJSONArray("list").toVods(o), o.optInt("page", 1), o.optInt("pageCount", 1))
    }

    fun search(siteKey: String, wd: String): List<Vod> {
        val o = getJSON("/api/list?site=${enc(siteKey)}&wd=${enc(wd)}")
        return o.optJSONArray("list").toVods(o)
    }

    fun detail(siteKey: String, id: String): Vod? {
        val o = getJSON("/api/detail?site=${enc(siteKey)}&id=${enc(id)}")
        val d = o.optJSONObject("data") ?: return null
        return d.toRemoteVod()
    }

    /** 播放：服务端返回相对地址（/proxy?...）就补上服务器前缀 */
    fun play(siteKey: String, flag: String, epUrl: String): String {
        val o = getJSON("/api/play?site=${enc(siteKey)}&flag=${enc(flag)}&url=${enc(epUrl)}")
        val u = o.optString("url")
        if (u.isEmpty()) throw RuntimeException(o.optString("error", "服务端没返回播放地址"))
        return if (u.startsWith("http")) u else base() + u
    }

    private fun enc(s: String) = java.net.URLEncoder.encode(s, "UTF-8")

    /** 服务端返回的图片是 /img?u=… 或 127.0.0.1:9978 代理地址，都要落到服务器上 */
    fun fixUrl(u: String): String {
        if (u.isEmpty()) return u
        if (u.startsWith("/")) return base() + u
        return u.replace("http://127.0.0.1:9978", base()).replace("http://localhost:9978", base())
    }

    const val MARK = "remote"
}

private fun org.json.JSONArray?.toVods(o: JSONObject): List<Vod> {
    if (this == null) return emptyList()
    val out = mutableListOf<Vod>()
    for (i in 0 until length()) {
        val m = optJSONObject(i) ?: continue
        out += Vod(
            id = m.optString("id"), name = m.optString("name"),
            pic = Remote.fixUrl(m.optString("pic")), remarks = m.optString("remarks"),
            typeName = m.optString("typeName"), content = m.optString("content"),
            year = m.optString("year"), area = m.optString("area"),
            playFrom = m.optJSONArray("playFrom")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList(),
            playUrls = m.optJSONArray("playUrls")?.let { g ->
                (0 until g.length()).map { gi ->
                    val ea = g.optJSONArray(gi) ?: return@map emptyList()
                    (0 until ea.length()).map { ei ->
                        val e = ea.optJSONObject(ei) ?: JSONObject()
                        Episode(e.optString("name"), e.optString("url"))
                    }
                }
            } ?: emptyList(),
        )
    }
    return out
}

private fun JSONObject.toRemoteVod(): Vod = Vod(
    id = optString("id"), name = optString("name"),
    pic = Remote.fixUrl(optString("pic")), remarks = optString("remarks"),
    typeName = optString("typeName"), content = optString("content"),
    year = optString("year"), area = optString("area"),
    playFrom = optJSONArray("playFrom")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList(),
    playUrls = optJSONArray("playUrls")?.let { g ->
        (0 until g.length()).map { gi ->
            val ea = g.optJSONArray(gi) ?: return@map emptyList()
            (0 until ea.length()).map { ei ->
                val e = ea.optJSONObject(ei) ?: JSONObject()
                Episode(e.optString("name"), e.optString("url"))
            }
        }
    } ?: emptyList(),
)