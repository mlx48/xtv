package com.mlx48.xtv

import android.content.Intent
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.RecyclerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class DetailActivity : AppCompatActivity() {
    private lateinit var title: TextView
    private lateinit var meta: TextView
    private lateinit var content: TextView
    private lateinit var flags: LinearLayout
    private lateinit var eps: RecyclerView
    private lateinit var status: TextView
    private var flagIndex = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_detail)
        title = findViewById(R.id.title)
        meta = findViewById(R.id.meta)
        content = findViewById(R.id.content)
        flags = findViewById(R.id.flags)
        eps = findViewById(R.id.eps)
        status = findViewById(R.id.status)
        val wDp = resources.configuration.screenWidthDp
        eps.layoutManager = GridLayoutManager(this, (wDp / 82).coerceIn(3, 10))

        title.text = intent.getStringExtra("name") ?: ""
        findViewById<Button>(R.id.back).setOnClickListener { finish() }

        val siteKey = intent.getStringExtra("site") ?: return
        val id = intent.getStringExtra("id") ?: return
        val site = Store.site
        val cfg = Store.config
        // 远程模式下没有本地配置对象，只要站点是同一台服务器的站点就继续
        if (site == null || site.key != siteKey || (cfg == null && site.api != Remote.MARK)) {
            status.text = "站点状态丢了，回上一页重进"
            return
        }
        status.text = "取详情…"
        lifecycleScope.launch {
            try {
                val v = withContext(Dispatchers.IO) { TvBox.detail(site, id) }
                if (v == null) { status.text = "详情为空"; return@launch }
                Store.vod = v
                render(v)
            } catch (e: Exception) {
                status.text = e.message ?: "详情加载失败"
            }
        }
    }

    private fun render(v: Vod) {
        status.text = ""
        title.text = v.name
        meta.text = listOf(v.typeName, v.year, v.area, v.remarks).filter { it.isNotBlank() }.joinToString(" · ")
        content.text = v.content.take(200)
        content.visibility = if (v.content.isBlank()) View.GONE else View.VISIBLE
        flags.removeAllViews()
        v.playFrom.forEachIndexed { i, f ->
            val b = Button(this)
            b.text = f
            b.textSize = 12f
            b.setBackgroundColor(if (i == flagIndex) 0xFF24406E.toInt() else 0xFF1A1E26.toInt())
            b.setOnClickListener { flagIndex = i; render(v) }
            flags.addView(b)
        }
        val list = v.playUrls.getOrNull(flagIndex) ?: emptyList()
        eps.adapter = EpAdapter(list) { ep ->
            startActivity(Intent(this, PlayerActivity::class.java).apply {
                putExtra("vod", v.name)
                putExtra("flag", v.playFrom.getOrNull(flagIndex) ?: "")
                putExtra("ep", ep.name)
                putExtra("url", ep.url)
            })
        }
        if (list.isEmpty()) {
            status.text = "这个线路没有剧集"
        }
    }

    class EpAdapter(
        private val list: List<Episode>,
        private val onClick: (Episode) -> Unit,
    ) : RecyclerView.Adapter<EpAdapter.H>() {
        class H(v: View) : RecyclerView.ViewHolder(v) {
            val name: TextView = v.findViewById(R.id.epName)
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): H =
            H(LayoutInflater.from(parent.context).inflate(R.layout.item_ep, parent, false))

        override fun onBindViewHolder(h: H, position: Int) {
            val e = list[position]
            h.name.text = e.name
            h.itemView.setOnClickListener { onClick(e) }
        }

        override fun getItemCount() = list.size
    }
}

class VodAdapter(private val onClick: (Vod) -> Unit) : RecyclerView.Adapter<VodAdapter.H>() {
    private var list: List<Vod> = emptyList()

    fun submit(items: List<Vod>) {
        list = items
        notifyDataSetChanged()
    }

    class H(v: View) : RecyclerView.ViewHolder(v) {
        val pic: ImageView = v.findViewById(R.id.pic)
        val name: TextView = v.findViewById(R.id.name)
        val remarks: TextView = v.findViewById(R.id.remarks)
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): H =
        H(LayoutInflater.from(parent.context).inflate(R.layout.item_vod, parent, false))

    override fun onBindViewHolder(h: H, position: Int) {
        val v = list[position]
        h.name.text = v.name
        h.remarks.text = v.remarks
        h.pic.setImageDrawable(null)
        ImgLoader.load(h.pic, v.pic)
        h.itemView.setOnClickListener { onClick(v) }
    }

    override fun getItemCount() = list.size
}

/** 极简图片加载：OkHttp + 内存缓存，够用且不引第三方库 */
object ImgLoader {
    private val cache = HashMap<String, android.graphics.Bitmap>()
    private val http = okhttp3.OkHttpClient()

    fun load(view: ImageView, url: String) {
        if (url.isBlank()) return
        // /img?u=… 是服务端图片代理，@Referer 后缀要原样带给它；普通直连图片才拆后缀改发请求头
        val proxied = url.contains("/img?u=")
        val clean = if (proxied) url else url.substringBefore("@Referer=")
        cache[clean]?.let { view.setImageBitmap(it); return }
        view.setImageResource(android.R.color.transparent)
        view.tag = clean
        Thread {
            try {
                val b = okhttp3.Request.Builder().url(clean)
                    .header("User-Agent", "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120 Mobile")
                if (!proxied) {
                    url.substringAfter("@Referer=", "").substringBefore("@").takeIf { it.isNotBlank() }
                        ?.let { b.header("Referer", it) }
                }
                val req = b.build()
                http.newCall(req).execute().use { r ->
                    val bytes = r.body?.bytes() ?: return@use
                    val bmp = android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    if (bmp != null) {
                        cache[clean] = bmp
                        view.post { if (view.tag == clean) view.setImageBitmap(bmp) }
                    }
                }
            } catch (e: Exception) {
                android.util.Log.e("xtv", "图片失败 $clean", e)
            }
        }.start()
    }
}