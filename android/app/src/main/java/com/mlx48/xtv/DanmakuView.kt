package com.mlx48.xtv

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.AttributeSet
import android.view.Choreographer
import android.view.View

/** 弹幕层：Canvas 逐帧绘制，滚动 / 顶部 / 底部 三种模式 */
class DanmakuView(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    private var items: List<DmItem> = emptyList()
    private var active = mutableListOf<DmItem>()
    private var idx = 0
    private var running = false
    var dmOn = true
    var fontSize = 32f
    var alphaValue = 1f
    var speedScale = 1f
    var areaRatio = 0.7f
    var outline = 2f

    /** 播放器把当前进度喂进来 */
    var position: () -> Float = { 0f }

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = android.graphics.Typeface.DEFAULT_BOLD
        textSize = fontSize
        strokeJoin = Paint.Join.ROUND
    }

    private val frame = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            if (!running) return
            invalidate()
            Choreographer.getInstance().postFrameCallback(this)
        }
    }

    fun setData(list: List<DmItem>) {
        items = list
        active.clear()
        idx = 0
        if (list.isNotEmpty()) seek(position())
    }

    fun seek(t: Float) {
        active.clear()
        val list = items
        var i = 0
        while (i < list.size && list[i].time < t - 6f) i++
        idx = i
        list.forEach { it.lane = -1; it.born = 0f; it.dead = false }
    }

    fun start() {
        if (running) return
        running = true
        Choreographer.getInstance().postFrameCallback(frame)
    }

    fun stop() {
        running = false
        Choreographer.getInstance().removeFrameCallback(frame)
    }

    override fun onDetachedFromWindow() {
        stop()
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val now = position()
        if (!dmOn || items.isEmpty()) return

        val w = width.toFloat()
        val h = height.toFloat()
        val fs = fontSize
        val lh = fs * 1.35f
        val rows = maxOf(1, (h * areaRatio / lh).toInt())

        val list = items
        while (idx < list.size && list[idx].time <= now) {
            val it = list[idx++]
            if (now - it.time > 6f) continue
            active += it
        }

        paint.textSize = fs
        paint.alpha = (alphaValue * 255).toInt().coerceIn(0, 255)

        val iter = active.iterator()
        while (iter.hasNext()) {
            val it = iter.next()
            if (it.born == 0f) {
                it.born = now
                it.width = paint.measureText(it.text)
                if (it.mode == 4 || it.mode == 5) {
                    it.lane = freeFixedLane(rows)
                    it.y = if (it.mode == 5) it.lane * lh + 4f else h * areaRatio - (it.lane + 1) * lh
                } else {
                    it.lane = freeScrollLane(rows, w)
                    it.y = it.lane * lh + 4f
                    it.speed = (w + it.width) / 8f * speedScale
                    it.x = w
                }
            }
            val age = now - it.born
            if (it.mode == 4 || it.mode == 5) {
                if (age > 4f) { iter.remove(); continue }
                drawOne(canvas, it, (w - it.width) / 2f, it.y)
            } else {
                val x = w - it.speed * age
                if (x + it.width < -20f) { iter.remove(); continue }
                it.x = x
                drawOne(canvas, it, x, it.y)
            }
        }
    }

    private fun drawOne(c: Canvas, it: DmItem, x: Float, y: Float) {
        val color = Color.rgb((it.color shr 16) and 0xff, (it.color shr 8) and 0xff, it.color and 0xff)
        if (outline > 0f) {
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = outline
            paint.color = Color.argb(200, 0, 0, 0)
            c.drawText(it.text, x, y + fontSize, paint)
        }
        paint.style = Paint.Style.FILL
        paint.color = color
        c.drawText(it.text, x, y + fontSize, paint)
    }

    private fun freeScrollLane(rows: Int, w: Float): Int {
        for (i in 0 until rows) {
            val busy = active.any { it.lane == i && it.mode !in 4..5 && it.x + it.width > w - 30f }
            if (!busy) return i
        }
        return (0 until rows).random()
    }

    private fun freeFixedLane(rows: Int): Int {
        for (i in 0 until rows) {
            if (active.none { it.lane == i && (it.mode == 4 || it.mode == 5) }) return i
        }
        return 0
    }
}