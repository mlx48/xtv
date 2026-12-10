package com.mlx48.xtv

import android.app.Application
import android.content.Context

class XtvApp : Application() {
    override fun onCreate() {
        super.onCreate()
        appContext = applicationContext
    }

    companion object {
        lateinit var appContext: Context
            private set
    }
}