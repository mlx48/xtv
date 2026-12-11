package com.mlx48.xtv

import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import android.text.InputType
import android.view.View
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.RecyclerView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : AppCompatActivity() {
    private lateinit var spinner: Spinner
    private lateinit var search: EditText
    private lateinit var status: TextView
    private lateinit var empty: TextView
    private lateinit var catRow: LinearLayout
    private lateinit var grid: RecyclerView
    private lateinit var adapter: VodAdapter

    private var configs: List<Config> = emptyList()
    private var sites: List<Site> = emptyList()
    private var current: Home? = null
    private var currentCat = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        spinner = findViewById(R.id.siteSpinner)
        search = findViewById(R.id.search)
        status = findViewById(R.id.status)
        empty = findViewById(R.id.empty)
        catRow = findViewById(R.id.catRow)
        grid = findViewById(R.id.grid)

        adapter = VodAdapter { v ->
            val s = Store.site ?: return@VodAdapter
            startActivity(Intent(this, DetailActivity::class.java).apply {
                putExtra("site", s.key)
                putExtra("id", v.id)
                putExtra("name", v.name)
            })
        }
        // 按屏幕宽度自适应列数：手机竖屏 3 列、横屏/平板更多，避免海报过大或过小
        val wDp = resources.configuration.screenWidthDp
        grid.layoutManager = GridLayoutManager(this, (wDp / 112).coerceIn(2, 7))
        grid.adapter = adapter

        findViewById<Button>(R.id.addSource).setOnClickListener { askSource() }
        findViewById<Button>(R.id.dmBase).setOnClickListener { askDanmakuBase() }
        findViewById<Button>(R.id.remoteBtn).setOnClickListener { askRemote() }
        findViewById<Button>(R.id.searchBtn).setOnClickListener { doSearch() }
        findViewById<Button>(R.id.lanBtn).setOnClickListener {
            startActivity(Intent(this, RemoteControlActivity::class.java))
        }

        spinner.onItemSelectedListener = object : android.widget.AdapterView.OnItemSelectedListener {
            override fun onItemSelected(p: android.widget.AdapterView<*>?, v: View?, pos: Int, id: Long) {
                if (pos in sites.indices) openSite(sites[pos])
            }
            override fun onNothingSelected(p: android.widget.AdapterView<*>?) {}
        }

        if (Store.sources(this).isEmpty()) empty.text = "还没有源：点右上角「＋源」粘贴 TVBox 配置地址"
        loadSites()

        // 手机遥控：手机推来的片名落到搜索框里直接搜
        LanControl.start(this)
        LanControl.onSearch = { t -> runOnUiThread { pushSearch(t) } }
        intent.getStringExtra("pushSearch")?.let { pushSearch(it) }
    }

    private fun pushSearch(text: String) {
        search.setText(text)
        doSearch()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.getStringExtra("pushSearch")?.let { pushSearch(it) }
    }

    private fun askSource() {
        val input = EditText(this).apply {
            hint = "TVBox 配置 json 地址"
            inputType = InputType.TYPE_TEXT_VARIATION_URI
            setPadding(40, 30, 40, 30)
        }
        AlertDialog.Builder(this)
            .setTitle("添加配置源")
            .setMessage("不内置任何源，配置地址由你自己提供")
            .setView(input)
            .setPositiveButton("添加") { _, _ ->
                val u = input.text.toString().trim()
                if (u.isNotEmpty()) addSource(u)
            }
            .setNeutralButton("清空全部", null)
            .setNegativeButton("取消", null)
            .show()
    }

    private fun addSource(url: String) {
        status.text = "正在加载源…"
        lifecycleScope.launch {
            try {
                val cfg = withContext(Dispatchers.IO) { TvBox.parseConfig(TvBox.get(url), url) }
                Store.addSource(this@MainActivity, url)
                status.text = "已加载 ${cfg.sites.size} 个站点"
                reloadSites()
            } catch (e: Exception) {
                status.text = ""
                Toast.makeText(this@MainActivity, e.message ?: "源加载失败", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun askRemote() {
        val input = EditText(this).apply {
            hint = "http://192.0.2.10:8080"
            setText(Store.remote(this@MainActivity))
        }
        AlertDialog.Builder(this)
            .setTitle("远程引擎")
            .setMessage("填电脑上 xtv / Docker / Windows 版的地址，就能用 jar 加密源；留空则只用本机 JSON 源。")
            .setView(input)
            .setPositiveButton("保存") { _, _ ->
                Store.setRemote(this, input.text.toString())
                loadSites()
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun askDanmakuBase() {
        val input = EditText(this).apply {
            hint = "https://你的弹幕服务/dm"
            setText(Store.danmakuBase(this@MainActivity))
        }
        AlertDialog.Builder(this)
            .setTitle("弹幕接口")
            .setMessage("不内置任何弹幕源，留空则不出弹幕")
            .setView(input)
            .setPositiveButton("保存") { _, _ ->
                Store.setDanmakuBase(this, input.text.toString())
                Toast.makeText(this, "已保存", Toast.LENGTH_SHORT).show()
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun loadSites() {
        lifecycleScope.launch {
            if (Remote.enabled()) {
                status.text = "连远程引擎…"
                try {
                    sites = withContext(Dispatchers.IO) { Remote.sites() }
                    configs = emptyList()
                    spinner.adapter = ArrayAdapter(
                        this@MainActivity, android.R.layout.simple_spinner_dropdown_item,
                        sites.map { it.name.ifBlank { it.key } }
                    )
                    status.text = "远程 ${Store.remote(this@MainActivity)} · ${sites.size} 个站点"
                    empty.text = if (sites.isEmpty()) "远程引擎没加载到站点，先在电脑端加源" else ""
                } catch (e: Exception) {
                    status.text = ""
                    empty.text = "连不上远程引擎：${e.message}"
                }
                return@launch
            }
            val urls = Store.sources(this@MainActivity)
            if (urls.isEmpty()) return@launch
            status.text = "加载站点…"
            val cfgs = withContext(Dispatchers.IO) {
                urls.mapNotNull { u ->
                    try { TvBox.parseConfig(TvBox.get(u), u) } catch (e: Exception) { null }
                }
            }
            configs = cfgs
            sites = cfgs.flatMap { it.sites }
            spinner.adapter = ArrayAdapter(
                this@MainActivity, android.R.layout.simple_spinner_dropdown_item,
                sites.map { it.name.ifBlank { it.key } }
            )
            status.text = "共 ${sites.size} 个站点"
            if (sites.isEmpty()) empty.text = "源里没有站点，检查配置地址"
        }
    }

    private fun reloadSites() = loadSites()

    private fun openSite(s: Site) {
        Store.site = s
        Store.config = configs.firstOrNull { it.sites.any { it.key == s.key } }
        currentCat = ""
        status.text = "加载中…"
        lifecycleScope.launch {
            try {
                val h = withContext(Dispatchers.IO) { TvBox.home(s) }
                current = h
                renderCats(h)
                adapter.submit(h.list)
                status.text = "${s.name} · ${h.list.size} 条"
                empty.visibility = if (h.list.isEmpty()) View.VISIBLE else View.GONE
                empty.text = "这个站点首页没内容，试试搜索"
            } catch (e: Exception) {
                status.text = ""
                adapter.submit(emptyList())
                empty.visibility = View.VISIBLE
                empty.text = e.message ?: "加载失败"
            }
        }
    }

    private fun renderCats(h: Home) {
        catRow.removeAllViews()
        fun chip(label: String, cat: String) {
            val b = Button(this)
            b.text = label
            b.textSize = 12f
            b.setBackgroundColor(if (cat == currentCat) 0xFF24406E.toInt() else 0xFF1A1E26.toInt())
            b.setTextColor(if (cat == currentCat) 0xFFCFE0FF.toInt() else 0xFFB6BDCB.toInt())
            b.setOnClickListener {
                currentCat = cat
                loadCat(cat)
            }
            catRow.addView(b)
        }
        chip("首页", "")
        h.classList.forEach { chip(it.second, it.first) }
    }

    private fun loadCat(cat: String) {
        val s = Store.site ?: return
        status.text = "加载中…"
        lifecycleScope.launch {
            try {
                val h = if (cat.isEmpty()) withContext(Dispatchers.IO) { TvBox.home(s) }
                else withContext(Dispatchers.IO) { TvBox.category(s, cat, 1) }
                current = h
                adapter.submit(h.list)
                status.text = "${s.name} · ${h.list.size} 条"
                renderCats(h)
            } catch (e: Exception) {
                status.text = ""
                Toast.makeText(this@MainActivity, e.message, Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun doSearch() {
        val s = Store.site ?: return
        val wd = search.text.toString().trim()
        if (wd.isEmpty()) { current?.let { adapter.submit(it.list) }; return }
        status.text = "搜索「$wd」…"
        lifecycleScope.launch {
            try {
                val list = withContext(Dispatchers.IO) { TvBox.search(s, wd) }
                adapter.submit(list)
                status.text = "搜索「$wd」· ${list.size} 条"
                empty.visibility = if (list.isEmpty()) View.VISIBLE else View.GONE
                empty.text = "没搜到"
            } catch (e: Exception) {
                status.text = ""
                Toast.makeText(this@MainActivity, e.message, Toast.LENGTH_LONG).show()
            }
        }
    }
}