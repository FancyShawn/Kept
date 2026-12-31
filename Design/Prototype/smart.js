var Smart = (() => {
  const pairs = [[0,90],[3,92],[14,93],[6,94]]
  const ignored = new Set(), kept = new Map(), expanded = new Set()
  let group = 0, archive = false, collections = [], drag = null
  let scan = 'done', progress = 0, timer, failed = []
  let scale = 1, x = 0, y = 0

  function sections() {
    const visible = active()
    const photos = visible.filter(a => !pairs.some(([a1,a2]) => a.id === a2 && visible.some(p => p.id === a1)))
    const years = new Map(), tags = new Map(), events = new Map(), used = new Set()
    function add(map, key, item) {
      if (!map.has(key)) map.set(key, [])
      map.get(key).push(item)
    }
    for (const item of photos) {
      if (item.kind !== '视频') add(years,item.date.slice(0,4),item)
      for (const tag of item.tags) add(tags,tag,item)
      add(events,item.date + item.place,item)
    }
    const recent = (a,b) => b.date.localeCompare(a.date)
    const cover = (list, preferred = []) => {
      const choice = preferred.map(id => list.find(a => a.id === id)).find(Boolean) ||
        list.find(a => !used.has(a.id)) || list[0]
      used.add(choice.id)
      return choice.id
    }
    const memories = Array.from(years, ([year, list]) => {
      list.sort((a,b) => Number(S.favs.has(b.id)) - Number(S.favs.has(a.id)) || recent(a,b))
      const chosen = list.slice(0,6)
      return {title:year+' 年', list:chosen, cover:cover(chosen,[0,14,6,10])}
    }).sort((a,b) => b.title.localeCompare(a.title))
    const groups = Array.from(tags, ([title,list]) => ({title,list}))
      .sort((a,b) => b.list.length - a.list.length)
      .map(row => ({...row, cover:cover(row.list)}))
    const outings = Array.from(events.values()).sort((a,b) => recent(a[0],b[0]))
      .map(list => ({title:list[0].place, date:list[0].date, list, cover:cover(list,[3,13,9,19])}))
    return [memories,groups,outings]
  }
  function open(index) {
    const c = collections[index]
    browse(c.date ? c.title+' · '+day(c.date) : c.title,c.list.map(a => a.id))
  }
  function expand(index) {
    if (expanded.has(index)) expanded.delete(index)
    else expanded.add(index)
    draw()
  }
  function day(date) {
    const [a,b,c] = date.split('-')
    return a+' 年 '+Number(b)+' 月 '+Number(c)+' 日'
  }
  function discoverSection(items, index) {
    if (!items.length) return ''
    const type = ['memory','tag','event'][index]
    const name = ['回忆','自动标签','拍摄事件'][index]
    const limit = [4,6,4][index], full = expanded.has(index)
    const cards = items.slice(0,full ? items.length : limit).map(row => {
      const caption = row.date ? day(row.date)+' · ' : ''
      const label = caption+row.list.length+' 项'
      const id = collections.push(row) - 1
      return '<button class="smart-cover" onclick="Smart.open('+id+')">'+
        '<img alt="" src="'+img(row.cover)+'">'+
        '<span class="smart-title"><strong>'+esc(row.title)+'</strong><span>'+label+'</span></span>'+
        (row.date ? icon('chevron-right',15) : '')+'</button>'
    }).join('')
    return '<section><div class="row smart-heading"><h2>'+name+'</h2><span class="muted">'+items.length+' 组</span>'+
      '<span class="grow"></span>'+(items.length > limit ?
      '<button class="link" aria-expanded="'+full+'" onclick="Smart.expand('+index+')">'+(full?'收起':'查看全部')+'</button>' : '')+
      '</div>'+(index === 0 ? '<p class="sub smart-explain">按年精选照片，优先收录收藏和较清晰的版本。</p>' : '')+
      '<div class="smart-grid smart-'+type+'">'+cards+'</div></section>'
  }
  function discover() {
    collections = []
    const content = sections().map(discoverSection).join('')
    return '<div class="page smart-page"><div class="head"><h1>发现</h1><span class="grow"></span>'+
      '<button class="btn" onclick="go(\'cleanup\')">智能清理 '+icon('arrow-right',15)+'</button></div>'+
      '<div class="scroll smart-discover">'+(content ||
        '<div class="smart-empty"><h2>还没有照片</h2><button class="btn" onclick="go(\'import\')">导入素材</button></div>')+
      '</div></div>'
  }

  function available() {
    const ids = new Set(active().map(a => a.id))
    return pairs.filter(pair => pair.every(id => ids.has(id)))
  }
  function current() {
    const all = available()
    const list = all.filter(([id]) => !ignored.has(id))
    const hidden = all.filter(([id]) => ignored.has(id))
    const pair = list.find(([id]) => id === group) || list[0]
    if (pair && pair[0] !== group) select(pair[0])
    return {list,hidden,pair}
  }
  function select(id) {
    group = id
    x = y = 0
    scale = 1
    drag = null
  }
  function step(delta) {
    const {list,pair} = current()
    const next = list[list.indexOf(pair)+delta]
    if (next) { select(next[0]); draw() }
  }
  function view(showIgnored) {
    archive = showIgnored
    draw()
  }
  function keep(id) {
    kept.set(group, id)
    draw()
  }
  function restore(id) {
    ignored.delete(id)
    select(id)
    view(false)
  }
  function skip() {
    const {list,pair} = current()
    if (!pair) return
    ignored.add(group)
    const next = list[list.indexOf(pair)+1] || list[0]
    select(next[0])
    draw()
    toast('已忽略这组，两个版本都保留','恢复建议',() => restore(pair[0]))
  }
  function fav(id) {
    if (S.favs.has(id)) S.favs.delete(id)
    else S.favs.add(id)
    draw()
  }
  function trash() {
    const {list,pair} = current()
    if (!pair) return
    const save = kept.get(group) ?? group
    const id = pair.find(i => i !== save), a = asset(id)
    const next = list[list.indexOf(pair)+1] || list[0]
    const warning = (S.favs.has(id) ? '这项素材已收藏。' : '')+
      (id === group ? '你选择保留压缩版。'+(a.kind === '实况' ? '压缩版不含实况视频。' : '') : '')
    const body = '<div class="row smart-inset"><img class="smart-thumb" alt="" src="'+img(id)+'">'+
      '<div class="grow"><h3>'+esc(a.name)+'</h3><p class="sub">'+esc(a.kind)+' · '+a.files.length+' 个文件 · '+esc(a.size)+'</p></div></div>'+
      (warning ? '<p class="warn smart-inset">'+warning+'</p>' : '')+
      '<p>保留 '+esc(asset(save).name)+'。移入回收站的素材可恢复，本次不释放空间。</p>'+
      '<p class="sub smart-estimate">之后彻底删除预计可释放 '+esc(a.size)+'，以原件复核为准。</p>'
    ask('将其余 1 项移入回收站？',body,'移入回收站',() => {
      if (!available().includes(pair)) return
      S.trash.add(id)
      kept.delete(group)
      select(next[0])
      draw()
      toast('已移入回收站，原件仍保留','恢复',() => {
        if (S.purged.has(id) || !S.trash.delete(id)) return
        select(pair[0])
        draw()
      })
    })
  }
  function clamp(v,lo,hi) { return Math.min(hi,Math.max(lo,v)) }
  function sync() {
    const bound = (scale - 1) / 2
    x = clamp(x,-bound,bound)
    y = clamp(y,-bound,bound)
    const deck = document.querySelector('.smart-deck')
    if (!deck) return
    deck.style.setProperty('--smart-zoom',scale)
    deck.style.setProperty('--smart-x',x*100+'%')
    deck.style.setProperty('--smart-y',y*100+'%')
    deck.classList.toggle('smart-zoomed',scale > 1)
    deck.querySelector('.smart-factor').textContent = scale === 1 ? '适应' : scale+'×'
    deck.querySelector('.smart-out').disabled = scale === 1
    deck.querySelector('.smart-in').disabled = scale === 4
  }
  function zoom(level,px=0,py=0) {
    const next = clamp(level,1,4)
    x = px + (x-px)*next/scale
    y = py + (y-py)*next/scale
    scale = next
    sync()
  }
  function magnify(e) {
    const b = e.currentTarget.getBoundingClientRect()
    zoom(scale > 1 ? 1 : 2,(e.clientX-b.left)/b.width-.5,(e.clientY-b.top)/b.height-.5)
  }
  function down(e) {
    if (scale === 1 || e.button !== 0) return
    e.currentTarget.setPointerCapture(e.pointerId)
    drag = {pointer:e.pointerId,x:e.clientX,y:e.clientY}
  }
  function move(e) {
    if (!drag || e.pointerId !== drag.pointer) return
    x += (e.clientX-drag.x)/e.currentTarget.clientWidth
    y += (e.clientY-drag.y)/e.currentTarget.clientHeight
    drag.x = e.clientX
    drag.y = e.clientY
    sync()
  }
  function key(e) {
    if (archive || e.metaKey || e.ctrlKey || e.altKey || S.page !== 'cleanup') return false
    const {pair} = current()
    if (!pair) return false
    if (e.shiftKey && e.key.startsWith('Arrow') && scale > 1) {
      x += e.key === 'ArrowLeft' ? .08 : e.key === 'ArrowRight' ? -.08 : 0
      y += e.key === 'ArrowUp' ? .08 : e.key === 'ArrowDown' ? -.08 : 0
      sync()
    } else if (e.key === 'ArrowLeft') step(-1)
    else if (e.key === 'ArrowRight') step(1)
    else if (e.key === '1' || e.key === '2') keep(pair[Number(e.key)-1])
    else if (e.key === '0') zoom(1)
    else if (e.key === '-' || e.key === '+') zoom(scale+(e.key === '-' ? -1 : 1))
    else return false
    e.preventDefault()
    return true
  }
  function missingPreviews() {
    return active().filter(a => !pairs.flat().includes(a.id) && !onDisk(a.id)).slice(-2).map(a => a.id)
  }
  function start(mode = 'running') {
    clearInterval(timer)
    scan = mode
    if (scan !== 'paused') progress = 0
    scan = mode === 'paused' || mode === 'running' ? 'running' : 'repairing'
    draw()
    timer = setInterval(() => {
      progress += scan === 'running' ? .055 : .2
      if (progress >= 1) {
        clearInterval(timer)
        failed = scan === 'running' ? missingPreviews() : []
        scan = failed.length ? 'partial' : 'done'
        if (S.page === 'cleanup') draw()
      } else {
        const meter = document.querySelector('.smart-meter')
        if (meter) meter.innerHTML = meterText()
      }
    },400)
  }
  function pause() {
    clearInterval(timer)
    scan = 'paused'
    draw()
  }
  function pending() { return active().filter(a => failed.includes(a.id)) }
  function meterText() {
    const total = scan === 'repairing' ? pending().length : active().length
    return '<progress max="1" value="'+progress+'"></progress>'+Math.floor(total*progress)+' / '+total
  }
  function status() {
    if (scan === 'partial' && pending().length) return `
      <span class="warn">${pending().length} 项缺少预览</span><button class="btn small" onclick="Smart.fix()">补齐并重试…</button>`
    if (scan === 'done' || scan === 'partial') return `
      <span class="sub">已分析 ${active().length} 项</span>
      <button class="btn small" onclick="Smart.start()">${icon('refresh-cw',13)} 重新分析</button>`
    const paused = scan === 'paused'
    return `<span class="sub">${paused?'分析已暂停':scan==='repairing'?'正在补齐预览':'正在查找相似照片'}</span>
      <span class="smart-meter">${meterText()}</span>
      ${scan==='repairing'?'':paused?'<button class="btn small" onclick="Smart.start(\'paused\')">继续</button>':'<button class="btn small" onclick="Smart.pause()">暂停</button>'}`
  }
  function fix() {
    const files = pending()
    ask('补齐 '+files.length+' 项预览？',
      '<p>其余 '+(active().length-files.length)+' 项已完成分析。将从可用原件重新生成本机预览，只重试以下素材。</p>'+
      files.map(a => '<div class="row smart-estimate"><img class="smart-thumb" src="'+img(a.id)+'" alt="">'+esc(a.name)+'</div>').join(''),
      '补齐并重试',() => start('repairing'))
  }
  function why() {
    const {pair} = current()
    if (!pair) return
    dialog('为什么推荐这张照片？',`
      <p>两张照片的画面相似。${esc(asset(pair[0]).name)} 的预览保留了更多纹理，另一张文件较小，疑似经过压缩。</p>
      <div class="smart-evidence">${pair.map(id => `<div class="row">
        <img src="${img(id)}" alt="" class="smart-thumb"><span class="grow">${esc(asset(id).name)}</span>
        <span>${esc(asset(id).size)}</span></div>`).join('')}</div>
      <p class="sub">仅比较同组预览。文件大小含配套文件，不能单独用于判断画质。</p>
      <p class="sub smart-estimate">双击放大，拖动或按 Shift 和方向键同步查看同一区域。按 1 或 2 选择保留左图或右图。</p>`)
  }
  function tile(id, save) {
    const a = asset(id), selected = save === id, recommended = id === group
    const marked = S.favs.has(id)
    return `<div class="smart-tile">
      <div class="smart-frame ${selected?'smart-selected':''}" title="双击放大，拖动同步查看"
        onpointerdown="Smart.down(event)" onpointermove="Smart.move(event)"
        onlostpointercapture="Smart.release()" ondblclick="Smart.magnify(event)">
        <img src="${img(id)}" alt="${esc(a.name)}" draggable="false">
      </div>
      <div class="row smart-file">
        <div class="grow">
          <div class="row smart-name"><strong title="${esc(a.name)}">${esc(a.name)}</strong>
            <button class="smart-heart" aria-label="${marked?'取消收藏':'加入收藏'}" aria-pressed="${marked}" onclick="Smart.fav(${id})">${icon('heart',15)}</button>
          </div>
          <div class="sub">${recommended?'同组预览更清晰':'疑似压缩副本'} · ${esc(a.size)}${onDisk(id) && !S.disk?' · 离线预览':''}</div>
        </div>
        <button class="btn smart-pick" aria-pressed="${selected}" onclick="Smart.keep(${id})" title="${recommended?'按 1 保留左图':'按 2 保留右图'}">
          ${selected?icon('check',16):icon('circle',15)}${selected?'已选保留':'改留这张'}</button>
      </div></div>`
  }
  function compare(pair,list) {
    const save = kept.get(group) ?? group
    const a = asset(group), index = list.indexOf(pair)
    return `<div class="scroll smart-work">
      <div class="smart-deck ${scale>1?'smart-zoomed':''}" style="--smart-zoom:${scale};--smart-x:${x*100}%;--smart-y:${y*100}%">
        <div class="row wrap smart-where">
          <div class="row grow"><h2>${esc(a.place)}</h2><span class="sub">${day(a.date)}</span></div>
          <div class="row smart-zoom"><span class="sub">同步缩放</span>
            <button aria-label="缩小" class="iconbtn smart-out" onclick="Smart.change(-1)" ${scale===1?'disabled':''}>${icon('minus',15)}</button>
            <button class="smart-factor" title="适应窗口 (0)" onclick="Smart.zoom(1)">${scale===1?'适应':scale+'×'}</button>
            <button aria-label="放大" class="iconbtn smart-in" onclick="Smart.change(1)" ${scale===4?'disabled':''}>${icon('plus',15)}</button>
          </div>
        </div>
        <div class="smart-duo">${pair.map(id=>tile(id,save)).join('')}</div>
        <div class="row smart-pages">
          <button class="iconbtn" aria-label="上一组" onclick="Smart.step(-1)" ${index===0?'disabled':''}>${icon('chevron-left',18)}</button>
          <span>${index+1} / ${list.length} 组</span>
          <button class="iconbtn" aria-label="下一组" onclick="Smart.step(1)" ${index===list.length-1?'disabled':''}>${icon('chevron-right',18)}</button>
        </div>
      </div>
    </div>
    <div class="foot smart-foot">
      <div class="grow"><h3>保留 ${esc(asset(save).name)}</h3><div class="sub">${save!==group && a.kind==='实况'?'<span class="warn">压缩版不含实况视频。</span> ':''}其余 1 项可恢复，本次不释放空间。</div></div>
      <button class="btn ghost" onclick="Smart.skip()">忽略这组</button>
      <button class="btn primary" onclick="Smart.trash()">将其余 1 项移入回收站…</button>
    </div>`
  }
  function ignoredRows(hidden) {
    return `<div class="scroll"><p class="sub">已保留两个版本。恢复建议后可重新比较。</p>
      ${hidden.map(pair => `<div class="row smart-ignored">
      <div class="row">${pair.map(id=>`<img class="smart-thumb" alt="${esc(asset(id).name)}" src="${img(id)}">`).join('')}</div>
      <div class="grow"><h3>${esc(asset(pair[0]).place)}</h3><div class="sub">${day(asset(pair[0]).date)}</div></div>
      <button class="btn" onclick="Smart.restore(${pair[0]})">恢复建议</button></div>`).join('')}</div>`
  }
  function empty(hidden) {
    let title = '未发现相似照片', action = '<button class="btn" onclick="go(\'discover\')">返回发现</button>'
    if (archive) {
      title = '没有已忽略的组'
      action = '<button class="btn" onclick="Smart.view(false)">查看相似照片</button>'
    } else if (scan==='running' || scan==='repairing' || scan==='paused') {
      title = scan==='paused'?'分析已暂停':scan==='running'?'正在查找相似照片':'正在补齐预览'
      action = '<span class="muted">已有结果会显示在这里。</span>'
    } else if (scan==='partial' && pending().length) {
      title = '还有 '+pending().length+' 项未能分析'
      action = '<button class="btn" onclick="Smart.fix()">补齐并重试…</button>'
    } else if (hidden.length) {
      title = '其余 '+hidden.length+' 组已忽略'
      action = '<button class="btn" onclick="Smart.view(true)">查看已忽略</button>'
    } else if (pairs.some(pair=>pair.some(id=>S.trash.has(id)))) {
      title = '本轮已处理完'
      action = '<button class="btn" onclick="go(\'trash\')">查看回收站</button>'
    }
    return '<div class="smart-empty"><h2>'+title+'</h2>'+action+'</div>'
  }
  function cleanup() {
    const {pair,list,hidden} = current()
    return `<div class="page smart-page">
      <div class="head"><h1>智能清理</h1><span class="grow"></span><div class="row wrap smart-status" role="status">${status()}</div></div>
      <div class="bar smart-bar">
        <div class="seg">
          <button aria-pressed="${!archive}" onclick="Smart.view(false)">相似照片 ${list.length}</button>
          <button aria-pressed="${archive}" onclick="Smart.view(true)">已忽略 ${hidden.length}</button>
        </div><span class="grow"></span>
        ${!archive && pair?`<button class="btn ghost small muted" onclick="Smart.why()">${icon('info',15)} 推荐依据</button>`:''}
      </div>
      ${archive && hidden.length ? ignoredRows(hidden) : !archive && pair ? compare(pair,list) : empty(hidden)}
    </div>`
  }
  function demo(state) {
    clearInterval(timer)
    archive = false
    scan = state === 'partial' ? 'partial' : 'done'
    failed = scan === 'partial' ? missingPreviews() : []
    if (state==='compare' && available().length) {
      select(available()[0][0])
      ignored.delete(group)
      kept.delete(group)
    }
    go('cleanup')
    if (state === 'running') start()
  }
  return {render:() => S.page==='discover' ? discover() : cleanup(),demo,key,open,expand,view,keep,fav,skip,restore,trash,
    zoom,change:n=>zoom(scale+n),magnify,down,move,release:()=>{drag=null},step,start,pause,fix,why}
})()
