const $ = (id) => document.getElementById(id);

const S = {
  sites: [],
  sources: [],
  site: null,
  cat: '',
  page: 1,
  pageCount: 1,
  list: [],
  classes: [],
  vod: null,
  flag: 0,
  title: '',
  dm: {
    items: [], idx: 0, on: true, size: 34, alpha: 1, speed: 1, area: 0.7, outline: 2,
    rows: [], active: [], font: 'bold {{S}}px "PingFang SC","Microsoft YaHei",sans-serif',
  },
};

function toast(msg) {
  const t = $('toast');
  t.textContent = msg;
  t.style.display = 'block';
  clearTimeout(toast._t);
  toast._t = setTimeout(() => (t.style.display = 'none'), 2600);
}

async function api(path, opt) {
  const r = await fetch(path, opt);
  let j = null;
  try { j = await r.json(); } catch (e) { throw new Error('服务返回异常'); }
  if (!j.ok) throw new Error(j.error || '请求失败');
  return j;
}

// ---------- 侧栏 ----------

async function loadState() {
  const j = await api('/api/state');
  S.sites = j.sites || [];
  S.sources = j.sources || [];
  if (j.danmakuBase !== undefined) $('dmBaseBtn').title = j.danmakuBase ? '弹幕接口：' + j.danmakuBase : '还没配弹幕接口';
  renderSites();
}

function renderSites() {
  const box = $('siteList');
  box.innerHTML = '';
  if (!S.sources.length) {
    box.innerHTML = '<div class="empty" style="padding:26px 8px">还没有源<br>把 TVBox 配置 json 地址粘到下面</div>';
  }
  for (const src of S.sources) {
    const d = document.createElement('div');
    d.className = 'src';
    d.innerHTML = `<span title="${esc(src)}">${esc(src.replace(/^https?:\/\//, ''))}</span><button title="删除">✕</button>`;
    d.querySelector('button').onclick = async (e) => {
      e.stopPropagation();
      if (!confirm('删除这个源？')) return;
      await api('/api/sources?url=' + encodeURIComponent(src), { method: 'DELETE' });
      await loadState();
      if (S.site && !S.sites.find((x) => x.key === S.site)) resetMain();
    };
    box.appendChild(d);
  }
  const title = document.createElement('div');
  title.className = 'side-title';
  title.textContent = '站点 ' + S.sites.length;
  box.appendChild(title);

  for (const s of S.sites) {
    const d = document.createElement('div');
    d.className = 'site' + (s.spider ? ' spider' : '') + (S.site === s.key ? ' on' : '');
    d.innerHTML = `<i class="dot"></i><span>${esc(s.name)}</span>`;
    d.onclick = () => selectSite(s);
    box.appendChild(d);
  }
}

function resetMain() {
  S.site = null; S.list = []; S.classes = []; S.cat = ''; S.page = 1;
  $('grid').innerHTML = '';
  $('chips').innerHTML = '';
  $('empty').style.display = 'block';
  $('empty').textContent = '先在左边加一个 TVBox 配置源，再选站点';
  $('status').textContent = '未选择站点';
  renderSites();
}

async function addSource() {
  const u = $('srcInput').value.trim();
  if (!u) return;
  $('status').textContent = '正在加载源…';
  try {
    await api('/api/sources', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ url: u }),
    });
    $('srcInput').value = '';
    await loadState();
    $('status').textContent = '源已加载，共 ' + S.sites.length + ' 个站点';
  } catch (e) {
    $('status').textContent = '';
    toast(e.message);
  }
}

// ---------- 列表 ----------

async function selectSite(s) {
  S.site = s.key; S.cat = ''; S.page = 1; S.list = []; S.classes = [];
  renderSites();
  $('status').textContent = s.name + ' · 加载中…';
  $('empty').style.display = 'none';
  $('grid').innerHTML = '';
  try {
    const j = await api('/api/home?site=' + encodeURIComponent(s.key));
    const d = j.data || {};
    S.classes = d.class || [];
    S.list = d.list || [];
    S.page = d.page || 1;
    S.pageCount = d.pageCount || 1;
    renderChips();
    renderGrid(S.list);
    $('status').textContent = s.name + ' · ' + S.list.length + ' 条';
    if (!S.list.length) $('empty').textContent = '这个站点首页没返回内容，试试搜索或换分类';
  } catch (e) {
    $('status').textContent = s.name;
    $('empty').style.display = 'block';
    $('empty').textContent = e.message;
  }
}

function renderChips() {
  const box = $('chips');
  box.innerHTML = '';
  const mk = (name, val) => {
    const b = document.createElement('div');
    b.className = 'chip' + (S.cat === val ? ' on' : '');
    b.textContent = name;
    b.onclick = () => { S.cat = val; S.page = 1; loadList(); };
    box.appendChild(b);
  };
  if (S.classes.length) {
    mk('首页', '');
    S.classes.forEach((c) => mk(c.name, c.id));
  }
}

async function loadList(more) {
  if (!S.site) return;
  const cur = more ? S.page + 1 : S.page;
  $('status').textContent = '加载中…';
  try {
    const j = await api('/api/list?site=' + encodeURIComponent(S.site) + '&cat=' + encodeURIComponent(S.cat) + '&page=' + cur);
    const d = j.data || {};
    S.list = more ? S.list.concat(d.list || []) : (d.list || []);
    S.page = d.page || cur;
    S.pageCount = d.pageCount || 1;
    renderGrid(S.list);
    renderChips();
    $('status').textContent = `第 ${S.page}/${S.pageCount} 页 · ${S.list.length} 条`;
    if (S.page < S.pageCount) addMore();
  } catch (e) {
    $('status').textContent = '';
    toast(e.message);
  }
}

function addMore() {
  const b = document.createElement('div');
  b.style.cssText = 'text-align:center;padding:16px';
  b.innerHTML = '<button>加载更多</button>';
  b.querySelector('button').onclick = () => { b.remove(); loadList(true); };
  $('wrap').appendChild(b);
}

function renderGrid(list) {
  const g = $('grid');
  g.innerHTML = '';
  if (!list.length) {
    $('empty').style.display = 'block';
    if (!$('empty').textContent) $('empty').textContent = '没有内容';
    return;
  }
  $('empty').style.display = 'none';
  for (const v of list) {
    const c = document.createElement('div');
    c.className = 'card';
    c.innerHTML = `<div class="pic"><img loading="lazy" src="${esc(v.pic || '')}" onerror="this.style.opacity=0">${v.remarks ? `<span class="rm">${esc(v.remarks)}</span>` : ''}</div><div class="nm" title="${esc(v.name)}">${esc(v.name)}</div>`;
    c.onclick = () => openDetail(v);
    g.appendChild(c);
  }
}

async function doSearch() {
  const wd = $('q').value.trim();
  if (!S.site) { toast('先在左边选一个站点'); return; }
  if (!wd) { loadList(); return; }
  $('status').textContent = '搜索中…';
  try {
    const j = await api('/api/list?site=' + encodeURIComponent(S.site) + '&wd=' + encodeURIComponent(wd));
    S.list = j.list || [];
    renderGrid(S.list);
    $('status').textContent = `搜索「${wd}」· ${S.list.length} 条`;
  } catch (e) {
    $('status').textContent = '';
    toast(e.message);
  }
}

// ---------- 详情 ----------

async function openDetail(v) {
  $('sheet').classList.add('on');
  $('detail').innerHTML = '<div class="empty">正在取详情…</div>';
  try {
    const j = await api('/api/detail?site=' + encodeURIComponent(S.site) + '&id=' + encodeURIComponent(v.id));
    S.vod = j.data;
    S.flag = 0;
    renderDetail();
  } catch (e) {
    $('detail').innerHTML = `<div class="empty">${esc(e.message)}</div>`;
  }
}

function renderDetail() {
  const v = S.vod;
  const tabs = (v.playFrom || []).map((f, i) =>
    `<div class="chip${i === S.flag ? ' on' : ''}" data-flag="${i}">${esc(f)}</div>`).join('');
  const eps = ((v.playUrls || [])[S.flag] || []).map((e, i) =>
    `<div class="ep" data-ep="${i}" title="${esc(e.name)}">${esc(e.name)}</div>`).join('');
  $('detail').innerHTML = `
    <div class="dhead">
      <img src="${esc(v.pic || '')}" onerror="this.style.opacity=0">
      <div>
        <h2>${esc(v.name)}</h2>
        <div class="meta">${[v.typeName, v.year, v.area].filter(Boolean).map(esc).join(' · ')}</div>
        <div class="meta">${v.remarks ? esc(v.remarks) : ''}</div>
        <div class="desc">${esc((v.content || '').slice(0, 400))}</div>
      </div>
    </div>
    <div class="flags">${tabs}</div>
    <div class="eps">${eps || '<div class="meta">这个线路没有剧集</div>'}</div>
    <div style="text-align:right;margin-top:14px"><button id="dClose">关闭</button></div>`;
  $('dClose').onclick = () => $('sheet').classList.remove('on');
  $('detail').querySelectorAll('.chip[data-flag]').forEach((el) => {
    el.onclick = () => { S.flag = +el.dataset.flag; renderDetail(); };
  });
  $('detail').querySelectorAll('.ep').forEach((el) => {
    el.onclick = () => {
      const e = S.vod.playUrls[S.flag][+el.dataset.ep];
      $('sheet').classList.remove('on');
      playEpisode(e, S.vod.playFrom[S.flag]);
    };
  });
}

// ---------- 播放 ----------

let hls = null;

async function playEpisode(ep, flag) {
  $('player').classList.add('on');
  $('pTitle').textContent = (S.vod ? S.vod.name : '') + ' · ' + ep.name;
  $('status').textContent = '正在解析播放地址…';
  try {
    const j = await api('/api/play?site=' + encodeURIComponent(S.site) + '&url=' + encodeURIComponent(ep.url) + '&flag=' + encodeURIComponent(flag || ''));
    startVideo(j.url);
    loadDanmaku(S.vod ? S.vod.name : '', ep.name);
    $('status').textContent = '';
  } catch (e) {
    $('status').textContent = '';
    toast(e.message);
  }
}

function startVideo(u) {
  const v = $('video');
  if (hls) { hls.destroy(); hls = null; }
  if (/\.m3u8(\?|$)/i.test(u) && window.Hls && Hls.isSupported()) {
    hls = new Hls({ lowLatencyMode: false, maxBufferLength: 30 });
    hls.loadSource(u);
    hls.attachMedia(v);
    hls.on(Hls.Events.ERROR, (_, d) => { if (d.fatal) toast('播放出错：' + d.details); });
  } else {
    v.src = u;
  }
  v.play().catch(() => {});
}

const fmt = (t) => {
  if (!isFinite(t)) return '00:00';
  const m = Math.floor(t / 60), s = Math.floor(t % 60);
  return String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0');
};

function bindPlayer() {
  const v = $('video');
  v.onclick = () => { $('pctl').classList.toggle('hide'); };
  v.ondblclick = () => toggleFull();
  v.onplay = () => { $('bPlay').textContent = '❚❚'; };
  v.onpause = () => { $('bPlay').textContent = '▶'; };
  v.ontimeupdate = () => {
    if (!v.duration) return;
    $('tNow').textContent = fmt(v.currentTime);
    $('tAll').textContent = fmt(v.duration);
    if (!seeking) $('seek').value = String((v.currentTime / v.duration) * 1000);
  };
  let seeking = false;
  $('seek').oninput = () => { seeking = true; };
  $('seek').onchange = () => {
    if (v.duration) v.currentTime = (v.value / 1000) * v.duration;
    seeking = false;
    dmReset(v.currentTime);
  };
  $('bPlay').onclick = () => { v.paused ? v.play() : v.pause(); };
  $('bBack10').onclick = () => { v.currentTime = Math.max(0, v.currentTime - 10); dmReset(v.currentTime); };
  $('bFwd10').onclick = () => { v.currentTime = Math.min(v.duration || 0, v.currentTime + 10); dmReset(v.currentTime); };
  $('bClose').onclick = closePlayer;
  $('bFull').onclick = toggleFull;
  const rates = [1, 1.25, 1.5, 2, 0.75];
  $('bRate').onclick = () => {
    const i = (rates.indexOf(v.playbackRate) + 1) % rates.length;
    v.playbackRate = rates[i];
    $('bRate').textContent = rates[i].toFixed(2).replace(/0$/, '') + 'x';
  };
  $('bDm').onclick = () => {
    S.dm.on = !S.dm.on;
    $('bDm').style.opacity = S.dm.on ? 1 : .4;
    toast(S.dm.on ? '弹幕开' : '弹幕关');
  };
  $('bDmSet').onclick = () => $('dmpanel').classList.toggle('on');
  document.addEventListener('keydown', (e) => {
    if (!$('player').classList.contains('on')) return;
    if (e.code === 'Space') { e.preventDefault(); $('bPlay').click(); }
    else if (e.code === 'ArrowLeft') $('bBack10').click();
    else if (e.code === 'ArrowRight') $('bFwd10').click();
    else if (e.code === 'KeyF') toggleFull();
    else if (e.code === 'KeyD') $('bDm').click();
    else if (e.code === 'Escape') closePlayer();
  });
  const bind = (id, key, scale) => {
    const el = $(id);
    el.oninput = () => {
      S.dm[key] = +el.value * (scale || 1);
      $(id + 'V').textContent = el.value;
      dmReset(v.currentTime);
    };
  };
  bind('dmSize', 'size');
  bind('dmAlpha', 'alpha', 0.01);
  bind('dmSpeed', 'speed', 0.01);
  bind('dmArea', 'area', 0.01);
  bind('dmOutline', 'outline');
}

function toggleFull() {
  const p = $('player');
  if (!document.fullscreenElement) p.requestFullscreen && p.requestFullscreen();
  else document.exitFullscreen && document.exitFullscreen();
}

function closePlayer() {
  const v = $('video');
  v.pause(); v.removeAttribute('src'); v.load();
  if (hls) { hls.destroy(); hls = null; }
  $('player').classList.remove('on');
  $('dmpanel').classList.remove('on');
  S.dm.items = []; S.dm.active = [];
}

// ---------- 弹幕 ----------

async function loadDanmaku(name, episode) {
  S.dm.items = []; S.dm.active = []; S.dm.idx = 0;
  if (!name) return;
  try {
    const j = await api('/api/danmaku?name=' + encodeURIComponent(name) + '&episode=' + encodeURIComponent(episode || ''));
    if (j.empty) { toast(j.reason || '没有匹配到弹幕'); return; }
    S.dm.items = parseDanmakuXML(j.xml);
    S.dm.items.sort((a, b) => a.t - b.t);
    toast('弹幕 ' + S.dm.items.length + ' 条');
  } catch (e) {
    toast('弹幕：' + e.message);
  }
}

function parseDanmakuXML(xml) {
  const out = [];
  if (!xml) return out;
  const re = /<d p="([^"]+)"[^>]*>([\s\S]*?)<\/d>/g;
  let m;
  while ((m = re.exec(xml))) {
    const p = m[1].split(',');
    const text = decodeXML(m[2]);
    if (!text) continue;
    out.push({
      t: parseFloat(p[0]) || 0,
      mode: parseInt(p[1] || '1', 10),
      size: parseInt(p[2] || '25', 10),
      color: parseInt(p[3] || '16777215', 10),
      text,
      lane: -1,
      x: 0, y: 0, w: 0, speed: 0, born: 0, done: false,
    });
  }
  return out;
}

function decodeXML(s) {
  return s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'").replace(/&amp;/g, '&').trim();
}

function dmReset(t) {
  S.dm.active = [];
  let i = 0;
  while (i < S.dm.items.length && S.dm.items[i].t < t - 8) i++;
  S.dm.idx = i;
  S.dm.items.forEach((it) => { it.lane = -1; it.done = false; });
}

function dmTick() {
  const cv = $('dmCanvas');
  const v = $('video');
  const dpr = window.devicePixelRatio || 1;
  if (cv.width !== Math.floor(cv.clientWidth * dpr) || cv.height !== Math.floor(cv.clientHeight * dpr)) {
    cv.width = Math.floor(cv.clientWidth * dpr);
    cv.height = Math.floor(cv.clientHeight * dpr);
  }
  const ctx = cv.getContext('2d');
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, cv.clientWidth, cv.clientHeight);

  const W = cv.clientWidth, H = cv.clientHeight;
  const ct = v.currentTime || 0;
  const items = S.dm.items;
  if (!S.dm.on || !items.length) { requestAnimationFrame(dmTick); return; }

  const fs = S.dm.size;
  const lh = fs * 1.25;
  const rows = Math.max(1, Math.floor((H * S.dm.area) / lh));

  while (S.dm.idx < items.length && items[S.dm.idx].t <= ct) {
    const it = items[S.dm.idx++];
    if (ct - it.t > 6) continue;
    S.dm.active.push(it);
  }

  ctx.textBaseline = 'top';
  ctx.lineJoin = 'round';

  for (const it of S.dm.active) {
    const age = ct - it.t;
    if (it.born === 0) {
      it.born = ct;
      ctx.font = `bold ${fs}px "PingFang SC","Microsoft YaHei",sans-serif`;
      it.w = ctx.measureText(it.text).width;
      if (it.mode === 4 || it.mode === 5) {
        it.lane = freeFixedLane(rows, it.mode);
        it.y = it.mode === 5 ? 4 + it.lane * lh : H * S.dm.area - (it.lane + 1) * lh;
        it.die = 4;
      } else {
        it.lane = freeScrollLane(rows, lh, W);
        it.y = 4 + it.lane * lh;
        it.speed = ((W + it.w) / 8) * S.dm.speed;
        it.x = W;
      }
    }
    if (it.mode === 4 || it.mode === 5) {
      if (age - (it.born - it.t) > it.die) continue;
      drawText(ctx, it, (W - it.w) / 2, it.y, fs);
    } else {
      const x = W - it.speed * (ct - it.born);
      it.x = x;
      if (x + it.w < -10) { it.done = true; continue; }
      drawText(ctx, it, x, it.y, fs);
    }
  }
  S.dm.active = S.dm.active.filter((it) => !it.done);
  // 清掉过期的固定弹幕
  S.dm.active = S.dm.active.filter((it) => it.born === 0 || (it.mode !== 4 && it.mode !== 5) || (ct - it.born) < it.die);

  requestAnimationFrame(dmTick);
}

function freeScrollLane(rows, lh, W) {
  for (let i = 0; i < rows; i++) {
    let busy = false;
    for (const a of S.dm.active) {
      if (a.lane === i && a.mode !== 4 && a.mode !== 5 && a.x + a.w > W - 30) { busy = true; break; }
    }
    if (!busy) return i;
  }
  return Math.floor(Math.random() * rows);
}

function freeFixedLane(rows) {
  for (let i = 0; i < rows; i++) {
    let busy = false;
    for (const a of S.dm.active) if (a.lane === i && (a.mode === 4 || a.mode === 5)) { busy = true; break; }
    if (!busy) return i;
  }
  return 0;
}

function drawText(ctx, it, x, y, fs) {
  const color = '#' + (it.color & 0xffffff).toString(16).padStart(6, '0');
  ctx.globalAlpha = S.dm.alpha;
  ctx.font = `bold ${fs}px "PingFang SC","Microsoft YaHei",sans-serif`;
  if (S.dm.outline > 0) {
    ctx.lineWidth = S.dm.outline;
    ctx.strokeStyle = 'rgba(0,0,0,.85)';
    ctx.strokeText(it.text, x, y);
  }
  ctx.fillStyle = color;
  ctx.fillText(it.text, x, y);
  ctx.globalAlpha = 1;
}

function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

// ---------- 设置弹幕接口 ----------

async function editDanmakuBase() {
  const cur = await api('/api/danmaku-base');
  const base = prompt('弹幕接口地址（danmu_api 之类，留空则不出弹幕）', cur.base || '');
  if (base === null) return;
  await api('/api/danmaku-base', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ base }),
  });
  toast(base ? '弹幕接口已保存' : '弹幕接口已清空');
}

// ---------- 启动 ----------

$('srcAdd').onclick = addSource;
$('srcInput').onkeydown = (e) => { if (e.key === 'Enter') addSource(); };
$('qBtn').onclick = doSearch;
$('q').onkeydown = (e) => { if (e.key === 'Enter') doSearch(); };
$('dmBaseBtn').onclick = editDanmakuBase;
$('sheet').onclick = (e) => { if (e.target === $('sheet')) $('sheet').classList.remove('on'); };
$('menuBtn').onclick = () => $('side').classList.toggle('open');

bindPlayer();
requestAnimationFrame(dmTick);
loadState().catch((e) => toast(e.message));
if (window.innerWidth < 780) $('menuBtn').style.display = 'block';