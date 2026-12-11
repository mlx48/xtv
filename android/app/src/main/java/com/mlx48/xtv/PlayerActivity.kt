package com.mlx48.xtv

import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import androidx.media3.common.MediaItem
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class PlayerActivity : AppCompatActivity() {
    private var player: ExoPlayer? = null
    private lateinit var dmView: DanmakuView
    private lateinit var title: TextView
    private lateinit var dmBtn: Button
    /// 顶部工具条：默认收起，点一下屏幕才出来（3 秒后自动收）
    private lateinit var topBar: View
    private val hideBar = Runnable { topBar.visibility = View.GONE }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_player)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val vod = intent.getStringExtra("vod") ?: ""
        val flag = intent.getStringExtra("flag") ?: ""
        val epName = intent.getStringExtra("ep") ?: ""
        val epUrl = intent.getStringExtra("url") ?: ""
        title = findViewById(R.id.pTitle)
        dmView = findViewById(R.id.dmView)
        dmBtn = findViewById(R.id.dmToggle)
        topBar = findViewById(R.id.topBar)
        topBar.visibility = View.GONE
        // 移动端：首次点击屏幕出现工具条，再点收起；放着一动不动 3 秒自动收
        dmView.setOnClickListener {
            if (topBar.visibility == View.VISIBLE) {
                topBar.removeCallbacks(hideBar)
                topBar.visibility = View.GONE
            } else {
                revealBar()
            }
        }
        topBar.setOnClickListener { revealBar() }
        title.text = "$vod · $epName"

        dmView.fontSize = Store.fontSize(this).toFloat()
        dmView.start()

        findViewById<Button>(R.id.close).setOnClickListener { finish() }
        findViewById<Button>(R.id.dmMinus).setOnClickListener { setFont(-2) }
        findViewById<Button>(R.id.dmPlus).setOnClickListener { setFont(2) }
        dmBtn.setOnClickListener {
            dmView.dmOn = !dmView.dmOn
            dmBtn.text = if (dmView.dmOn) "弹幕" else "弹幕关"
        }

        if (intent.getBooleanExtra("direct", false)) {
            startPlay(epUrl)
            return
        }

        val site = Store.site
        val cfg = Store.config
        if (site == null || cfg == null) {
            Toast.makeText(this, "站点状态丢了，回上一页重进", Toast.LENGTH_LONG).show()
            finish(); return
        }

        lifecycleScope.launch {
            try {
                val url = withContext(Dispatchers.IO) { TvBox.playUrl(cfg, site, flag, epUrl) }
                startPlay(url)
                loadDanmaku(vod, epName)
            } catch (e: Exception) {
                Toast.makeText(this@PlayerActivity, e.message ?: "播放地址解析失败", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun revealBar() {
        topBar.visibility = View.VISIBLE
        topBar.removeCallbacks(hideBar)
        topBar.postDelayed(hideBar, 3000)
    }

    private fun setFont(delta: Int) {
        val v = (Store.fontSize(this) + delta).coerceIn(14, 72)
        Store.setFontSize(this, v)
        dmView.fontSize = v.toFloat()
        dmView.seek(player?.currentPosition?.div(1000f) ?: 0f)
        Toast.makeText(this, "弹幕字号 $v", Toast.LENGTH_SHORT).show()
    }

    private fun startPlay(url: String) {
        val pv = findViewById<PlayerView>(R.id.playerView)
        val p = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(this))
            .build()
        player = p
        pv.player = p
        p.setMediaItem(MediaItem.fromUri(url))
        p.prepare()
        p.playWhenReady = true
        dmView.position = { (player?.currentPosition ?: 0L) / 1000f }
        p.addListener(object : androidx.media3.common.Player.Listener {
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                Toast.makeText(
                    this@PlayerActivity,
                    "播放失败：${error.errorCodeName}\n这条线路可能需要网盘登录或换线路",
                    Toast.LENGTH_LONG
                ).show()
            }
        })
    }

    private fun loadDanmaku(name: String, ep: String) {
        val base = Store.danmakuBase(this)
        if (base.isBlank()) return
        lifecycleScope.launch {
            try {
                val list = withContext(Dispatchers.IO) { DanmakuClient.fetch(base, name, ep) }
                if (list.isNotEmpty()) {
                    dmView.setData(list)
                    dmView.seek(player?.currentPosition?.div(1000f) ?: 0f)
                }
            } catch (_: Exception) {
            }
        }
    }

    override fun onPause() {
        super.onPause()
        player?.pause()
    }

    override fun onDestroy() {
        dmView.stop()
        player?.release()
        player = null
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE)
        }
    }
}