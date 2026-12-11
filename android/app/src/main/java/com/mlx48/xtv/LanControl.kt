package com.mlx48.xtv

import android.content.Context
import android.util.Log
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.Collections
import java.util.concurrent.Executors

/**
 * 局域网遥控：电视端起一个极简 HTTP 服务（默认 9978），手机浏览器扫码即用。
 * 能力只有三件：推文字到电视（搜索 / 直接播链接）、传文件、在电视上播放收到的文件。
 * 不内置任何源，也不向外发任何请求，所有数据都留在这台电视上。
 */
object LanControl {
    const val PORT = 9978
    private const val TAG = "xtv-lan"

    private var server: ServerSocket? = null
    private var pool = Executors.newCachedThreadPool()
    private var inbox: File? = null
    private val files = Collections.synchronizedList(mutableListOf<File>())

    /** 手机推来一段文字：交给前台界面去搜索 */
    @Volatile var onSearch: ((String) -> Unit)? = null
    /** 收到新文件 / 列表变化：界面刷新用 */
    @Volatile var onFilesChanged: (() -> Unit)? = null
    /** 手机上点播放：交给自己去开播放页 */
    @Volatile var onPlay: ((File) -> Unit)? = null
    @Volatile var onPlayUrl: ((String) -> Unit)? = null

    fun start(ctx: Context, port: Int = PORT): Boolean {
        if (server?.isClosed == false) return true
        inbox = File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "inbox").apply { mkdirs() }
        files.clear()
        files.addAll(inbox!!.listFiles()?.sortedByDescending { it.lastModified() } ?: emptyList())
        return try {
            val s = ServerSocket()
            s.reuseAddress = true
            s.bind(InetSocketAddress(port))
            server = s
            pool = Executors.newCachedThreadPool()
            Thread {
                while (true) {
                    val c = try { s.accept() } catch (e: Exception) { break }
                    pool.execute { runCatching { handle(c) }.onFailure { Log.w(TAG, "handle: ${it.message}") } }
                }
            }.apply { isDaemon = true; name = "xtv-lan" }.start()
            Log.i(TAG, "服务已启动 ${url()}")
            true
        } catch (e: Exception) {
            Log.w(TAG, "启动失败：${e.message}")
            false
        }
    }

    fun stop() {
        runCatching { server?.close() }
        server = null
    }

    fun running(): Boolean = server?.isClosed == false

    fun received(): List<File> = files.toList()

    fun deleteAll() {
        files.forEach { runCatching { it.delete() } }
        files.clear()
        onFilesChanged?.invoke()
    }

    fun url(): String = "http://${ip()}:$PORT"

    /** 取本机局域网 IPv4（跳过回环和虚拟网卡） */
    fun ip(): String {
        val cands = mutableListOf<Pair<Int, String>>()
        runCatching {
            for (nif in NetworkInterface.getNetworkInterfaces()) {
                if (!nif.isUp || nif.isLoopback || nif.isVirtual) continue
                val name = nif.name.lowercase()
                if (name.startsWith("docker") || name.startsWith("veth") || name.startsWith("utun")) continue
                for (a in nif.inetAddresses) {
                    if (a is Inet4Address && !a.isLoopbackAddress) {
                        val s = a.hostAddress ?: continue
                        // 常见家用网段排前面，方便扫码时拿到对的那张网卡
                        val rank = when {
                            s.startsWith("192.168" + ".") -> 0
                            s.startsWith("10" + ".") -> 1
                            s.startsWith("172" + ".") -> 2
                            else -> 3
                        }
                        cands += rank to s
                    }
                }
            }
        }
        return cands.sortedBy { it.first }.firstOrNull()?.second ?: "127.0.0.1"
    }

    // ---------------------------------------------------------------- HTTP

    private fun handle(sock: Socket) {
        sock.use { s ->
            s.soTimeout = 15000
            val input = BufferedInputStream(s.getInputStream())
            val out = s.getOutputStream()

            val head = readHead(input) ?: return
            val lines = head.split("\r\n")
            val req = lines.firstOrNull()?.split(" ") ?: return
            if (req.size < 2) return
            val method = req[0].uppercase()
            val path = req[1]
            val headers = mutableMapOf<String, String>()
            for (i in 1 until lines.size) {
                val idx = lines[i].indexOf(':')
                if (idx > 0) headers[lines[i].substring(0, idx).trim().lowercase()] =
                    lines[i].substring(idx + 1).trim()
            }
            val pathOnly = path.substringBefore('?')
            val query = parseQuery(path.substringAfter('?', ""))
            val len = headers["content-length"]?.toIntOrNull() ?: 0
            val body = if (len > 0) readN(input, len) else ByteArray(0)
            val ctype = headers["content-type"] ?: ""

            when {
                method == "GET" && (pathOnly == "/" || pathOnly == "/index.html") ->
                    send(out, 200, "text/html; charset=utf-8", page().toByteArray())

                method == "GET" && pathOnly == "/api/state" ->
                    sendJson(out, stateJson())

                method == "POST" && pathOnly == "/api/text" -> {
                    val text = textOf(body, ctype).trim()
                    if (text.isEmpty()) sendJson(out, """{"ok":false,"msg":"空内容"}""")
                    else sendJson(out, dispatchText(text))
                }

                method == "POST" && pathOnly == "/api/upload" -> {
                    val saved = saveUpload(query["name"], body, ctype)
                    sendJson(out, if (saved != null)
                        """{"ok":true,"name":${quote(saved.name)}}"""
                    else """{"ok":false,"msg":"没收到文件内容"}""")
                }

                method == "POST" && pathOnly == "/api/play" -> {
                    val n = query["name"] ?: ""
                    val f = files.firstOrNull { it.name == n }
                    if (f == null) sendJson(out, """{"ok":false,"msg":"没有这个文件"}""")
                    else { onPlay?.invoke(f); sendJson(out, """{"ok":true}""") }
                }

                method == "POST" && pathOnly == "/api/clear" -> {
                    deleteAll(); sendJson(out, """{"ok":true}""")
                }

                else -> send(out, 404, "text/plain; charset=utf-8", "not found".toByteArray())
            }
        }
    }

    private fun dispatchText(text: String): String {
        val isUrl = text.startsWith("http://") || text.startsWith("https://") ||
            text.startsWith("magnet:") || (text.contains("://") && !text.contains(" "))
        if (isUrl) {
            onPlayUrl?.invoke(text)
            return """{"ok":true,"kind":"url","msg":"已在电视上开始播放"}"""
        }
        onSearch?.invoke(text)
        return """{"ok":true,"kind":"search","msg":"已推送到电视搜索"}"""
    }

    private fun textOf(body: ByteArray, ctype: String): String {
        if (ctype.contains("multipart/")) return ""
        val raw = String(body, Charsets.UTF_8)
        if (ctype.contains("json")) {
            val m = Regex("\"(?:text|t)\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"").find(raw)
            return m?.groupValues?.get(1)?.replace("\\\"", "\"")?.replace("\\n", "\n") ?: ""
        }
        val q = parseQuery(raw)
        return q["text"] ?: q["t"] ?: raw.trim()
    }

    /** 两种都认：?name=xxx 的原始上传（手机页默认），以及标准 multipart/form-data */
    private fun saveUpload(name: String?, body: ByteArray, ctype: String): File? {
        val dir = inbox ?: return null
        dir.mkdirs()
        if (name != null && name.isNotBlank()) {
            val safe = sanitize(name)
            val f = File(dir, safe)
            f.outputStream().use { it.write(body) }
            files.add(0, f)
            onFilesChanged?.invoke()
            return f
        }
        val b = Regex("boundary=(.+)").find(ctype)?.groupValues?.get(1)?.trim()?.trim('"') ?: return null
        val sep = "--$b".toByteArray()
        var start = indexOf(body, sep, 0)
        while (start >= 0) {
            val headStart = start + sep.size
            val next = indexOf(body, sep, headStart)
            if (next < 0) break
            val part = body.copyOfRange(headStart, next)
            val headerEnd = indexOf(part, "\r\n\r\n".toByteArray(), 0)
            if (headerEnd > 0) {
                val headText = String(part, 0, headerEnd, Charsets.UTF_8)
                val fn = Regex("filename=\"([^\"]*)\"").find(headText)?.groupValues?.get(1)
                if (!fn.isNullOrBlank()) {
                    var data = part.copyOfRange(headerEnd + 4, part.size)
                    if (data.size >= 2 && data[data.size - 2] == '\r'.code.toByte() && data[data.size - 1] == '\n'.code.toByte()) {
                        data = data.copyOfRange(0, data.size - 2)
                    }
                    val f = File(dir, sanitize(fn))
                    f.outputStream().use { it.write(data) }
                    files.add(0, f)
                    onFilesChanged?.invoke()
                    return f
                }
            }
            start = next
        }
        return null
    }

    private fun sanitize(n: String): String {
        val base = n.substringAfterLast('/').substringAfterLast('\\')
        val cleaned = base.map { if (it == '/' || it == '\\' || it == ':' || it == '*' || it == '?' ||
            it == '"' || it == '<' || it == '>' || it == '|') '_' else it }.joinToString("")
        return if (cleaned.isBlank()) "file-${System.currentTimeMillis()}" else cleaned.take(120)
    }

    private fun readHead(input: InputStream): String? {
        val sb = ByteArrayOutputStream()
        var last4 = 0
        while (true) {
            val c = input.read()
            if (c < 0) return if (sb.size() > 0) sb.toString("UTF-8") else null
            sb.write(c)
            last4 = (last4 shl 8) or c
            if (last4 == 0x0D0A0D0A) break
            if (sb.size() > 65536) break
        }
        return sb.toString("UTF-8")
    }

    private fun readN(input: InputStream, n: Int): ByteArray {
        val buf = ByteArray(n)
        var read = 0
        while (read < n) {
            val r = input.read(buf, read, n - read)
            if (r <= 0) break
            read += r
        }
        return if (read == n) buf else buf.copyOf(read)
    }

    private fun send(out: OutputStream, code: Int, type: String, body: ByteArray) {
        val head = "HTTP/1.1 $code ${if (code == 200) "OK" else "Not Found"}\r\n" +
            "Content-Type: $type\r\nContent-Length: ${body.size}\r\nCache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        out.write(head.toByteArray())
        out.write(body)
        out.flush()
    }

    private fun sendJson(out: OutputStream, json: String) =
        send(out, 200, "application/json; charset=utf-8", json.toByteArray())

    private fun stateJson(): String {
        val list = files.joinToString(",") {
            """{"name":${quote(it.name)},"size":${it.length()}}"""
        }
        return """{"ok":true,"url":${quote(url())},"files":[$list]}"""
    }

    private fun quote(s: String): String =
        "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ") + "\""

    private fun parseQuery(q: String): Map<String, String> {
        if (q.isBlank()) return emptyMap()
        return q.split("&").mapNotNull {
            val i = it.indexOf('=')
            if (i <= 0) null
            else URLDecoder.decode(it.substring(0, i), "UTF-8") to
                URLDecoder.decode(it.substring(i + 1), "UTF-8")
        }.toMap()
    }

    private fun indexOf(data: ByteArray, pat: ByteArray, from: Int): Int {
        if (pat.isEmpty() || data.size < pat.size) return -1
        var i = from
        outer@ while (i <= data.size - pat.size) {
            var j = 0
            while (j < pat.size) {
                if (data[i + j] != pat[j]) { i++; continue@outer }
                j++
            }
            return i
        }
        return -1
    }

    // ---------------------------------------------------------------- 手机页

    private fun page(): String = """
<!doctype html><html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>xtv 遥控</title>
<style>
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:#0f1115;color:#e8ebf0;font:15px/1.5 -apple-system,system-ui,"PingFang SC","Microsoft YaHei",sans-serif;padding:16px 14px 40px}
h1{font-size:17px;margin:0 0 4px}
.sub{color:#8d94a3;font-size:12px;margin-bottom:16px}
.card{background:#171b23;border:1px solid #232936;border-radius:14px;padding:14px;margin-bottom:12px}
h2{font-size:13px;color:#9aa3b2;margin:0 0 10px;font-weight:600}
input[type=text],input[type=url]{width:100%;background:#0f131a;border:1px solid #2a3140;color:#e8ebf0;border-radius:10px;padding:11px 12px;font-size:15px;outline:none}
input:focus{border-color:#3b6fd4}
.row{display:flex;gap:8px;margin-top:10px}
button{flex:1;background:#2a5bd7;border:0;color:#fff;border-radius:10px;padding:11px;font-size:14px;font-weight:600}
button.ghost{background:#1e2430;color:#c8d0dd;font-weight:500}
button:active{opacity:.75}
label.pick{display:block;border:1px dashed #384254;border-radius:10px;padding:16px;text-align:center;color:#9aa3b2;font-size:13px}
label.pick b{color:#e8ebf0}
.file{display:flex;align-items:center;gap:10px;padding:10px 0;border-top:1px solid #212734}
.file:first-of-type{border-top:0}
.file .n{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-size:14px}
.file .s{color:#767e8c;font-size:11px}
.file button{flex:none;padding:7px 12px;font-size:12px;border-radius:8px}
.toast{position:fixed;left:50%;bottom:22px;transform:translateX(-50%);background:#000d;color:#fff;padding:10px 16px;border-radius:20px;font-size:13px;opacity:0;transition:.25s;pointer-events:none}
.toast.on{opacity:1}
</style></head><body>
<h1>xtv 遥控</h1>
<div class="sub">手机和电视连同一个 WiFi，数据只走局域网</div>

<div class="card">
  <h2>推到电视上搜</h2>
  <input id="q" type="text" placeholder="片名，比如 沙丘" autocomplete="off">
  <div class="row"><button onclick="sendText()">在电视上搜索</button></div>
</div>

<div class="card">
  <h2>直接播链接</h2>
  <input id="u" type="url" placeholder="http(s)://… 或 magnet:" autocomplete="off">
  <div class="row"><button onclick="sendUrl()">在电视上播放</button></div>
</div>

<div class="card">
  <h2>传文件到电视</h2>
  <label class="pick" for="f"><b>点这里选文件</b><br>视频 / 字幕 / 配置文件都行</label>
  <input id="f" type="file" multiple style="display:none" onchange="upload(this.files)">
  <div id="prog" class="sub" style="margin:10px 0 0"></div>
</div>

<div class="card">
  <h2>电视上已收到的文件</h2>
  <div id="list" class="sub">读取中…</div>
  <div class="row" style="margin-top:12px"><button class="ghost" onclick="clearAll()">清空</button></div>
</div>

<div id="toast" class="toast"></div>
<script>
const T=document.getElementById('toast');
function toast(m){T.textContent=m;T.classList.add('on');clearTimeout(T._t);T._t=setTimeout(()=>T.classList.remove('on'),1800)}
async function post(p,body,ct){const r=await fetch(p,{method:'POST',headers:ct?{'Content-Type':ct}:{},body});return r.json()}
async function sendText(){const v=document.getElementById('q').value.trim();if(!v)return toast('先写点内容');
 try{const j=await post('/api/text',new URLSearchParams({text:v}),'application/x-www-form-urlencoded');toast(j.msg||'已发送')}catch(e){toast('发不出去：'+e.message)}}
async function sendUrl(){const v=document.getElementById('u').value.trim();if(!v)return toast('先粘个地址');
 try{const j=await post('/api/text',new URLSearchParams({text:v}),'application/x-www-form-urlencoded');toast(j.msg||'已发送')}catch(e){toast('发不出去：'+e.message)}}
async function upload(fs){if(!fs.length)return;const p=document.getElementById('prog');
 for(let i=0;i<fs.length;i++){const f=fs[i];p.textContent='上传中 '+(i+1)+'/'+fs.length+'：'+f.name+'（'+(f.size/1048576).toFixed(1)+' MB）';
  try{await post('/api/upload?name='+encodeURIComponent(f.name),f)}catch(e){p.textContent='失败：'+e.message;return}}
 p.textContent='传完了';toast('已传到电视');load()}
async function play(n){try{const j=await post('/api/play?name='+encodeURIComponent(n),'');toast(j.ok?'电视开始播放':'没找到这个文件')}catch(e){toast(e.message)}}
async function clearAll(){if(!confirm('清空电视上收到的文件？'))return;await post('/api/clear','');load();toast('已清空')}
function size(b){return b>1073741824?(b/1073741824).toFixed(1)+' GB':b>1048576?(b/1048576).toFixed(1)+' MB':(b/1024).toFixed(0)+' KB'}
async function load(){const l=document.getElementById('list');
 try{const r=await fetch('/api/state');const j=await r.json();
  if(!j.files||!j.files.length){l.textContent='还没有文件';return}
  l.innerHTML=j.files.map(function(f){var nm=f.name.replace(/[<>&]/g,'');var js=f.name.replace(/'/g,"\\'");
   return '<div class="file"><div class="n">'+nm+'<div class="s">'+size(f.size)+'</div></div><button onclick="play(\''+js+'\')">播放</button></div>'}).join('')
 }catch(e){l.textContent='读不到列表'}}
load();setInterval(load,5000)
</script></body></html>
    """.trimIndent()
}