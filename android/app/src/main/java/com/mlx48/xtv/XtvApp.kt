package com.mlx48.xtv

import android.app.Application
import android.content.Context
import android.content.Intent

class XtvApp : Application() {
    override fun onCreate() {
        super.onCreate()
        appContext = applicationContext
        // 局域网遥控：手机开网页就能推片名 / 推链接 / 传文件，界面没开也不耽误
        LanControl.start(this)
        LanControl.onPlayUrl = { u -> play(u, "手机推送") }
        LanControl.onPlay = { f -> play(f.absolutePath, f.name) }
    }

    private fun play(url: String, title: String) {
        startActivity(Intent(this, PlayerActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra("direct", true)
            putExtra("vod", title)
            putExtra("ep", "")
            putExtra("url", url)
        })
    }

    companion object {
        lateinit var appContext: Context
            private set
    }
}