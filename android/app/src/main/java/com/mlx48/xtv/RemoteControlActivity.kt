package com.mlx48.xtv

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter

/**
 * 电视上的「手机遥控」页：二维码 + 已收文件。
 * 手机上打开扫码后的网页，就能推文字、推链接、传文件过来。
 */
class RemoteControlActivity : AppCompatActivity() {
    private lateinit var filesBox: LinearLayout
    private lateinit var status: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_remote)
        filesBox = findViewById(R.id.rcFiles)
        status = findViewById(R.id.rcStatus)

        val started = LanControl.start(this)
        val url = LanControl.url()
        findViewById<TextView>(R.id.rcUrl).text = url
        val qrView = findViewById<ImageView>(R.id.rcQr)
        val dm = resources.displayMetrics
        val side = minOf((dm.heightPixels * 0.52f).toInt(), (dm.widthPixels * 0.30f).toInt())
        qrView.layoutParams = qrView.layoutParams.also { it.width = side; it.height = side }
        qrView.setImageBitmap(qr(url))
        if (!started) {
            Toast.makeText(this, "端口 9978 被占用了，关掉占用的程序再进", Toast.LENGTH_LONG).show()
        }
        findViewById<Button>(R.id.rcClose).setOnClickListener { finish() }

        LanControl.onFilesChanged = { runOnUiThread { render() } }
        LanControl.onPlay = { f -> runOnUiThread { playFile(f) } }
        LanControl.onPlayUrl = { u -> runOnUiThread { playUrl(u) } }
        LanControl.onSearch = { t -> runOnUiThread { pushSearch(t) } }
        render()
    }

    override fun onResume() {
        super.onResume()
        LanControl.start(this)
        render()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (isFinishing) LanControl.onFilesChanged = null
    }

    private fun render() {
        val list = LanControl.received()
        status.text = if (LanControl.running())
            "服务已开 · ${LanControl.ip()}:${LanControl.PORT} · 收到 ${list.size} 个文件"
        else "服务没起来，检查网络"
        filesBox.removeAllViews()
        if (list.isEmpty()) {
            val t = TextView(this).apply {
                text = "还没有文件。手机上选好文件，这里会立刻出现，点一下就能播。"
                setTextColor(Color.parseColor("#767E8C"))
                textSize = 12f
                setPadding(0, 12, 0, 12)
            }
            filesBox.addView(t)
            return
        }
        for (f in list) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(0, 6, 0, 6)
            }
            val col = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            }
            val name = TextView(this).apply {
                text = f.name
                setTextColor(Color.parseColor("#E8EBF0"))
                textSize = 13f
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.MIDDLE
                isFocusable = false
            }
            val sub = TextView(this).apply {
                text = sizeText(f.length())
                setTextColor(Color.parseColor("#767E8C"))
                textSize = 11f
                isFocusable = false
            }
            val play = Button(this).apply {
                text = "播放"
                textSize = 12f
                isFocusable = true
                setOnClickListener { playFile(f) }
            }
            col.addView(name)
            col.addView(sub)
            row.addView(col)
            row.addView(play)
            filesBox.addView(row)
        }
    }

    private fun playFile(f: java.io.File) {
        startActivity(Intent(this, PlayerActivity::class.java).apply {
            putExtra("direct", true)
            putExtra("vod", f.name)
            putExtra("ep", "")
            putExtra("url", f.absolutePath)
        })
    }

    private fun playUrl(u: String) {
        startActivity(Intent(this, PlayerActivity::class.java).apply {
            putExtra("direct", true)
            putExtra("vod", "手机推送")
            putExtra("ep", "")
            putExtra("url", u)
        })
    }

    /** 手机推来的片名：回到主页填进搜索框并搜 */
    private fun pushSearch(t: String) {
        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            putExtra("pushSearch", t)
        })
    }

    private fun sizeText(b: Long): String = when {
        b >= 1L shl 30 -> String.format("%.1f GB", b / 1073741824.0)
        b >= 1L shl 20 -> String.format("%.1f MB", b / 1048576.0)
        else -> "${b / 1024} KB"
    }

    private fun qr(text: String): Bitmap {
        val size = 720
        val hints = mapOf(
            EncodeHintType.CHARACTER_SET to "UTF-8",
            EncodeHintType.MARGIN to 1,
            EncodeHintType.ERROR_CORRECTION to com.google.zxing.qrcode.decoder.ErrorCorrectionLevel.M
        )
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size, hints)
        val bmp = Bitmap.createBitmap(matrix.width, matrix.height, Bitmap.Config.ARGB_8888)
        for (x in 0 until matrix.width) {
            for (y in 0 until matrix.height) {
                bmp.setPixel(x, y, if (matrix[x, y]) Color.BLACK else Color.WHITE)
            }
        }
        return bmp
    }
}