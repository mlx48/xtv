package com.mlx48.xtv

import android.content.Context
import android.content.SharedPreferences

/** 全局状态 + 本地存储（源列表 / 弹幕接口），不内置任何源 */
object Store {
    var config: Config? = null
    var site: Site? = null
    var vod: Vod? = null

    private fun prefs(c: Context): SharedPreferences = c.getSharedPreferences("xtv", Context.MODE_PRIVATE)

    fun sources(c: Context): List<String> =
        prefs(c).getString("sources", "")!!.split("\n").filter { it.isNotBlank() }

    fun addSource(c: Context, url: String) {
        val all = (sources(c) + url).distinct()
        prefs(c).edit().putString("sources", all.joinToString("\n")).apply()
    }

    fun removeSource(c: Context, url: String) {
        val all = sources(c).filter { it != url }
        prefs(c).edit().putString("sources", all.joinToString("\n")).apply()
    }

    /** 远程引擎地址（桌面端 / Docker / Windows 版），留空表示本机直连 JSON 源 */
    fun remote(c: Context): String = prefs(c).getString("remote", "") ?: ""

    fun setRemote(c: Context, url: String) {
        prefs(c).edit().putString("remote", url.trim()).apply()
    }

    fun danmakuBase(c: Context): String = prefs(c).getString("dmBase", "") ?: ""

    fun setDanmakuBase(c: Context, base: String) {
        prefs(c).edit().putString("dmBase", base.trim()).apply()
    }

    fun fontSize(c: Context): Int = prefs(c).getInt("dmSize", 32)

    fun setFontSize(c: Context, v: Int) {
        prefs(c).edit().putInt("dmSize", v).apply()
    }
}