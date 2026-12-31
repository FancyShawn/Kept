var Flow = (() => {
  const source = [30, 34, 35, 36]
  const archive = '旅行归档盘'
  const batches = [
    {ids:[12,13,14,15,16,17], from:'日本旅行', date:'2026-10-12', moved:[]},
    {ids:[6,7,8,9,28,29], from:'海岸漫游', date:'2026-09-18', moved:[]}
  ]
  const reminders = [{id:37, name:'IMG_6072', date:'2025-10-09', files:['JPG'], locations:['绿联 NAS']}]
  let picked = new Set(source), mode = 'normal', migrate = true
  let externalTab = false, checked = new Set(), query = '', openReminder = 37
  const available = () => source.filter(id => S.hidden.has(id) && !S.imported.has(id) && !S.purged.has(id) && !S.trash.has(id))
  const visible = id => !S.trash.has(id) && !S.purged.has(id) && !S.hidden.has(id)
  const countFiles = ids => ids.reduce((n,id) => n + asset(id).files.length, 0)
  const megabytes = ids => ids.reduce((n,id) => {
    const [value,unit] = asset(id).size.split(' ')
    return n + parseFloat(value) * ({GB:1000, MB:1, KB:0.001}[unit] || 1)
  },0)
  const size = ids => {
    const mb = megabytes(ids)
    return mb >= 1000 ? +(mb/1000).toFixed(2)+' GB' : mb < 1 && mb > 0 ? Math.round(mb*1000)+' KB' : +mb.toFixed(2)+' MB'
  }
  const summary = ids => `${ids.length} 项 · ${countFiles(ids)} 个文件 · ${size(ids)}`
  const thumb = (id,cls='fl-thumb') => `<img class="${cls}" src="${img(id)}" alt="">`
  const line = (label,value) => `<div class="row between fl-line"><span class="muted">${label}</span><span>${value}</span></div>`
  const empty = (symbol,title,text,action='') => `<div class="fl-empty">${icon(symbol,30)}<h2>${title}</h2><p class="muted">${text}</p>${action}</div>`
  const cancel = '<button class="btn" onclick="closeModal()">取消</button>'
  const done = '<button class="btn primary" onclick="closeModal()">完成</button>'
  const disabled = condition => condition ? 'disabled' : ''
  const historyLink = '<button class="btn ghost" onclick="go(\'history\')">'+icon('history')+'导入记录</button>'
  const galleryLink = '<button class="btn" onclick="go(\'gallery\')">返回图库</button>'
  const importLink = '<button class="btn" onclick="Flow.start()">'+icon('image-plus')+'导入素材</button>'
  const plan = () => {
    const ids = available().filter(id => picked.has(id))
    const candidates = S.disk && S.allocate ? [10,11].filter(id => visible(id) && !S.moves.has(id)) : []
    const blocked = S.reserve >= 128 || mode === 'space'
    const moves = migrate && ids.length && !blocked ? candidates : []
    const delta = megabytes(ids) - megabytes(moves)
    const change = delta===0 ? '无变化' : (delta > 0 ? '增加 ' : '减少 ')+Math.abs(delta).toFixed(1)+' MB'
    return {ids, candidates, blocked, moves, change, free:blocked ? 0 : 128-S.reserve}
  }
  function start(scenario='normal') {
    mode = scenario === 'plain' ? 'normal' : scenario
    migrate = scenario !== 'plain'
    picked = new Set(available())
    go('import')
  }
  function tile(id,context) {
    const a = asset(id), inactive = context === 'skipped'
    const on = context === 'trash' ? checked.has(id) : !inactive && picked.has(id)
    const action = inactive ? `Flow.inspect(${id})` : `Flow.toggle(${id})`
    return `<div class="fl-tile">
      <button class="fl-photo" onclick="${action}" onkeydown="Flow.key(event,${id})" aria-keyshortcuts="Space" aria-label="${inactive?'查看':'选择'} ${esc(a.name)}，${a.kind}，${a.size}" ${inactive?'':`aria-pressed="${on}"`}>
        ${thumb(id,'fl-image')}
        ${inactive?'':`<span class="fl-mark">${on?icon('check',14):''}</span>`}
      </button>
      ${inactive?'':`<button class="fl-zoom" onclick="Flow.inspect(${id})" aria-label="查看 ${esc(a.name)} 的详情">${icon('maximize-2',14)}</button>`}
      <button class="fl-caption" onclick="Flow.inspect(${id})"><span>${esc(a.name)}</span><span class="sub">${a.size}</span></button>
    </div>`
  }
  function key(event,id) {
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return
    if (event.key===' ') {
      event.preventDefault()
      if (!event.repeat) inspect(id)
      return
    }
    if (!['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(event.key)) return
    event.preventDefault()
    const grid = event.currentTarget.closest('.fl-grid')
    const tiles = [...grid.querySelectorAll('.fl-photo')]
    const columns = getComputedStyle(grid).gridTemplateColumns.split(' ').length
    const offset = {ArrowLeft:-1,ArrowRight:1,ArrowUp:-columns,ArrowDown:columns}[event.key]
    tiles[tiles.indexOf(event.currentTarget)+offset]?.focus()
  }
  function inspect(id) {
    const a = asset(id), trash = S.page === 'trash'
    const canPick = trash || available().includes(id)
    const on = trash ? checked.has(id) : picked.has(id)
    const status = trash ? '在回收站中，原件仍保留' : canPick ? '新素材 · 将复制到 Mac 本机' : S.hidden.has(id) ? '已撤回 · 可在导入记录中恢复显示' : '图库中已有相同素材，跳过复制'
    dialog(a.name, `${thumb(id,'fl-full')}<div class="fl-summary">
      ${line('拍摄日期',a.date)}${line('组成文件',a.files.join(' + ')+' · '+a.size)}${line('状态',status)}</div>`,
      canPick ? `<button class="btn" onclick="closeModal()">关闭</button><button class="btn primary" onclick="closeModal(); Flow.toggle(${id})">${on?'取消选择':'选中此项'}</button>` : done, 600)
  }
  function toggle(id) {
    const list = S.page === 'trash' ? checked : picked
    list.has(id) ? list.delete(id) : list.add(id)
    draw()
    document.querySelector(`.fl-photo[onclick="Flow.toggle(${id})"]`)?.focus({preventScroll:true})
  }
  function all() {
    const trash = S.page === 'trash', ids = trash ? trashList() : available(), set = trash ? checked : picked
    const clear = ids.every(id => set.has(id))
    ids.forEach(id => clear ? set.delete(id) : set.add(id))
    draw()
  }
  function options(target) {
    const {candidates} = plan()
    menu(target,[
      {label:'允许本次迁移旧原件',active:migrate && !!candidates.length,disabled:!candidates.length,action:flip},
      {label:'查看分配明细',disabled:!plan().ids.length,action:allocation},
      null,
      {label:'正常导入',active:mode==='normal',action:()=>setMode('normal')},
      {label:'模拟空间不足',active:mode==='space',action:()=>setMode('space')},
      {label:'模拟来源中断',active:mode==='partial',action:()=>setMode('partial')}
    ])
  }
  function setMode(value) { mode = value; draw() }
  function flip() { migrate = !migrate; draw() }
  function allocation() {
    const {ids,moves,blocked,free,change} = plan()
    dialog('存储分配明细',`<p class="muted">来源文件保留在原处。所有新素材将复制到 Mac 本机。</p>
      <div class="fl-summary">${line('本机可用',mode==='space'?'0 GB · 模拟':'128 GB')}${line('预留空间',S.reserve+' GB')}${line('预计还可存入',free+' GB')}${blocked?'':line('预计本机占用',change)}</div>
      ${blocked?'<p class="warn">本机可用空间不足，请先释放空间或调整预留值。</p>':''}
      ${moves.length?`<h3 class="fl-section">先迁移 · Mac 本机 → ${archive}</h3>${files(moves)}<p class="sub">目标副本校验通过后移除本机原件。撤回导入不会移回旧原件。</p>`:''}
      <h3 class="fl-section">本次导入 · ${summary(ids)}</h3>${files(ids)}`,done,520)
  }
  const files = ids => ids.map(id=>`<div class="row fl-line">${thumb(id)}<span class="grow">${esc(asset(id).name)}<br><span class="sub">${asset(id).files.join(' + ')}</span></span><span class="muted">${asset(id).size}</span></div>`).join('')
  function previewPage() {
    const pending = available()
    const skip = [...source.filter(id => S.imported.has(id)),0,2].filter(id => visible(id) || S.hidden.has(id))
    const {ids,candidates,blocked,moves,free} = plan()
    const action = `${moves.length?`迁移 ${moves.length} 项旧原件并`:''}导入${ids.length?' '+ids.length+' 项':''}`
    return `<div class="page fl-page">
      <div class="head"><h1>导入预览</h1><span class="grow"></span>${historyLink}${pending.length?`<button class="iconbtn" aria-label="导入选项和演示情景" aria-haspopup="menu" title="导入选项和演示情景" onclick="Flow.options(this)">${icon('ellipsis',20)}</button>`:''}</div>
      <div class="scroll">
        <div class="row panel fl-route">
          ${icon('folder-open',21)}<div class="grow"><div class="sub">来源 · 只读</div><h3>相机存储卡</h3></div>
          ${icon('arrow-right',17)}
          ${icon('laptop',22)}<div class="grow"><div class="sub">存入位置</div><h3>Mac 本机</h3></div>
          <span class="muted fl-free">预计还可存入 ${free} GB</span>
        </div>
        ${pending.length?`<div class="row fl-section"><h2>新素材</h2><span class="muted">${pending.length}</span><span class="grow"></span><button class="link" onclick="Flow.all()">${ids.length===pending.length?'取消全选':'全选'}</button></div>
          <div class="fl-grid">${pending.map(id=>tile(id,'import')).join('')}</div>`:
          empty('circle-check','没有新素材','这张存储卡里的素材都已处理。可在导入记录中恢复显示，或重置演示后重新体验。','<button class="btn" onclick="resetDemo()">重置演示…</button>')}
        ${skip.length?`<details class="fl-skipped"><summary>已跳过 ${skip.length} 项<span class="sub">已导入过，不重复复制</span></summary>
        <div class="fl-grid">${skip.map(id=>tile(id,'skipped')).join('')}</div></details>`:''}
      </div>
      ${pending.length?`<div class="fl-notes" aria-live="polite">
        ${mode==='partial'?'<div class="row wrap"><span class="warn">演示来源中断 · 最后一项将暂停写入</span><button class="link" onclick="Flow.setMode(\'normal\')">恢复正常</button></div>':''}
        ${blocked?`<div class="row wrap"><span class="warn">本机可用空间不足，本次不会写入或迁移。</span>${mode==='space'&&S.reserve<128?'<button class="link" onclick="Flow.setMode(\'normal\')">模拟释放空间</button>':'<button class="link" onclick="Flow.setMode(\'normal\'); go(\'settings\')">调整预留空间</button>'}</div>`:
        ids.length && candidates.length?`<div class="row wrap"><div class="grow">${moves.length?`<strong>先迁移 ${moves.length} 项旧原件至${archive} · ${size(moves)}</strong><p class="sub">校验后移除本机原件，撤回导入不会移回。</p>`:'本次不移动旧原件，全部新素材将存入 Mac。'}</div>
        <button class="link" onclick="Flow.flip()">${moves.length?'仅本次不迁移':'恢复自动迁移'}</button></div>` : ''}</div>
        <div class="foot"><div class="row wrap grow fl-total">${ids.length?`<span>${summary(ids)}</span><button class="link" onclick="Flow.allocation()">分配明细</button>`:'请选择要导入的素材'}</div>
          <button class="btn" onclick="go('gallery')">取消</button>
          <button class="btn primary" onclick="Flow.commit()" ${disabled(!ids.length||blocked)}>${action}</button></div>`:`<div class="foot end">${galleryLink}</div>`}
    </div>`
  }
  function commit() {
    const {ids,blocked,moves} = plan()
    if (blocked || !ids.length) return
    const retry = mode==='partial' ? ids.splice(-1) : []
    const moved = ids.length ? moves : []
    moved.forEach(id => S.moves.add(id))
    ids.forEach(id => { S.hidden.delete(id); S.imported.add(id) })
    mode = 'normal'
    migrate = true
    picked = new Set(ids.length ? available() : retry)
    if (!ids.length) {
      draw()
      dialog('来源连接中断','<p>没有写入文件或迁移旧原件。请重新接入存储卡，再检查所选素材。</p>', '<button class="btn primary" onclick="closeModal()">重新检查</button>')
      return
    }
    const batch = {ids,from:'相机存储卡', date:'今天', moved, retry}
    batches.unshift(batch)
    go('history')
    record(0,true)
  }
  const state = b => ({
    shown:b.ids.filter(visible), hidden:b.ids.filter(id=>S.hidden.has(id)&&!S.purged.has(id)&&!S.trash.has(id)),
    gone:b.ids.filter(id=>S.purged.has(id)||S.trash.has(id)), failed:(b.retry||[]).filter(id=>available().includes(id))
  })
  function historyPage() {
    return `<div class="page fl-page"><div class="head"><h1>导入记录</h1><span class="grow"></span>${importLink}</div>
      <div class="scroll"><p class="muted">撤回会隐藏这批素材，保留文件和原件位置。可随时恢复显示。</p>
      ${batches.map((b,i)=>{
        const {shown,hidden,gone,failed} = state(b)
        return `<div class="fl-history">
          <button class="fl-stack" aria-label="查看${b.from}导入详情" onclick="Flow.record(${i})">${b.ids.slice(0,3).reverse().map(id=>thumb(id)).join('')}</button>
          <div class="grow"><div class="row wrap"><h3>${b.from}</h3><span class="sub">${b.date}</span></div>
          <p class="muted">${summary(b.ids)} · Mac 本机</p>
          ${failed.length?`<p class="warn">${failed.length} 项未写入</p>`:''}
          ${hidden.length?`<p class="muted">已隐藏 ${hidden.length} 项，文件仍保留</p>`:''}
          ${gone.length?`<p class="sub">${gone.length} 项已移入回收站或彻底删除</p>`:''}
          ${b.moved.length?`<p class="sub">已迁移 ${b.moved.length} 项旧原件至${archive}</p>`:''}</div>
          <div class="row fl-batch-controls"><button class="btn ghost" onclick="Flow.record(${i})">详情</button>
          ${hidden.length||shown.length?`<button class="btn" onclick="Flow.withdraw(${i})">${hidden.length?'恢复显示':'撤回导入…'}</button>`:''}</div></div>`
      }).join('')}</div></div>`
  }
  function record(i,result=false) {
    const b = batches[i], {shown,hidden,gone,failed} = state(b)
    dialog(result ? (failed.length?'已完成部分导入':'导入完成') : b.from+' · 导入详情',`
      <div class="fl-film">${b.ids.map(id=>thumb(id)).join('')}</div>
      <div class="fl-summary">${line('已导入',summary(b.ids))}${line('来源',b.from+' · 文件保留在原处')}${line('写入位置','Mac 本机')}
      ${hidden.length?line('已隐藏',hidden.length+' 项，文件仍保留'):''}${gone.length?line('已移入回收站或彻底删除',gone.length+' 项'):''}</div>
      ${b.moved.length?`<p>已将 ${b.moved.length} 项旧原件从 Mac 迁移至${archive}。撤回导入不会移回。</p><p class="sub">${b.moved.map(id=>esc(asset(id).name)).join('、')}</p>`:''}
      ${failed.length?`<p class="warn fl-section">来源连接中断，${esc(asset(failed[0]).name)} 未写入。</p><p>请重新接入存储卡，重试时只会选择未写入的素材。</p>`:''}
      <details class="fl-skipped"><summary>本批素材 · ${b.ids.length} 项</summary>${files(b.ids)}</details>`,
      `${hidden.length||shown.length?`<button class="btn ghost" onclick="Flow.withdraw(${i})">${hidden.length?'恢复显示':'撤回导入…'}</button>`:''}
       ${failed.length?`<button class="btn primary" autofocus onclick="Flow.retry(${i})">重试未写入项</button>`:shown.length?`<button class="btn primary" autofocus onclick="Flow.viewBatch(${i})">在图库中查看</button>`:done}`, 530)
  }
  function retry(i) {
    picked = new Set(state(batches[i]).failed)
    mode = 'normal'
    migrate = false
    go('import')
  }
  function viewBatch(i) { closeModal(); browse('本批导入',state(batches[i]).shown) }
  function restoreBatch(b) {
    const ids = state(b).hidden
    ids.forEach(id=>S.hidden.delete(id))
    closeModal()
    draw()
    toast('已恢复显示 '+ids.length+' 项','查看',()=>viewBatch(batches.indexOf(b)))
  }
  function withdraw(i) {
    const b = batches[i], {shown,hidden} = state(b)
    if (hidden.length) return restoreBatch(b)
    if (!shown.length) return
    ask('撤回这批导入？',`<p>将从图库隐藏 ${shown.length} 项，磁盘上的文件仍保留。可在导入记录中恢复显示。</p>
      ${b.moved.length?`<p class="fl-section">已迁移至${archive}的 ${b.moved.length} 项旧原件不会移回。</p>`:''}`,'撤回导入',()=>{
      shown.forEach(id=>S.hidden.add(id))
      draw()
      toast('已隐藏 '+shown.length+' 项，文件仍保留','恢复显示',()=>restoreBatch(b))
    })
  }

  // Recycle and irreversible deletion are separate operations, including in the demo.
  function recycle() { externalTab = false; checked.clear(); query = ''; go('trash') }
  function external() { externalTab = true; checked.clear(); query = ''; openReminder = reminders[0]?.id; go('trash') }
  const matches = a => (a.name+' '+a.date+' '+a.files.join(' ')).toLowerCase().includes(query.trim().toLowerCase())
  const trashList = () => [...S.trash].reverse().filter(id=>matches(asset(id)))
  const selected = () => [...checked].filter(id=>S.trash.has(id))
  function find(input) {
    const pos = input.selectionStart
    query = input.value
    checked.clear()
    draw()
    const field = document.getElementById('fl-query')
    field.focus()
    field.setSelectionRange(pos,pos)
  }
  function trashPage() {
    const ids = trashList(), sel = selected(), found = reminders.filter(matches)
    const search = externalTab ? '搜索外部副本' : '搜索回收站'
    const nothing = empty('search','没有符合条件的素材','请试试其他文件名或拍摄日期。',`<button class="link" onclick="Flow.${externalTab?'external':'recycle'}()">清除搜索</button>`)
    return `<div class="page fl-page">
      <div class="head">
        <div class="fl-tabs">
          <button aria-pressed="${!externalTab}" onclick="Flow.recycle()">回收站 <span>${S.trash.size}</span></button>
          <button aria-pressed="${externalTab}" onclick="Flow.external()">外部副本待核对 <span>${reminders.length}</span></button>
        </div>
        <span class="grow"></span>
        <input type="search" class="input" id="fl-query" value="${esc(query)}" oninput="if(!event.isComposing) Flow.find(this)" aria-label="${search}" placeholder="${search}">
      </div>
      ${externalTab?`<div class="scroll">
        ${found.length?`<p class="muted">受管原件已删除。请逐个核对其他位置的副本，再决定是否保留。</p>
          ${found.map(reminder).join('')}`:query?nothing:empty('circle-check','没有待核对的外部副本','从回收站彻底删除素材后，仍有外部副本时会在这里提醒你。')}</div>`:
        `<div class="scroll">${ids.length?`
          <div class="row wrap fl-recover"><span class="grow muted">移入后仍保留所有原件，恢复后可在图库中查看。</span>
          <button class="link" onclick="Flow.all()">${sel.length===ids.length?'取消全选':'全选'}</button></div>
          <div class="fl-grid">${ids.map(id=>tile(id,'trash')).join('')}</div>`:
          query?nothing:empty('trash-2','回收站是空的','移入这里的素材可以恢复。',galleryLink)}</div>
          ${ids.length?`<div class="foot">
            <span class="grow muted">${sel.length?'已选 '+summary(sel):'共 '+summary(ids)}</span>
            ${sel.length?`<button class="btn danger" onclick="Flow.purge()">彻底删除…</button><button class="btn primary" onclick="Flow.restore()">${icon('rotate-ccw')}恢复 ${sel.length} 项</button>`:
            query?'':'<button class="btn danger" onclick="Flow.purge(true)">清空回收站…</button>'}</div>`:''}`}
    </div>`
  }
  function restore() {
    const ids = selected()
    if (!ids.length) return
    ids.forEach(id=>S.trash.delete(id))
    checked.clear()
    query = ''
    draw()
    toast('已从回收站恢复 '+ids.length+' 项','查看',()=>browse('刚恢复的素材',ids.filter(visible)))
  }
  const onDisk = id => [0,22,24].includes(id) || S.moves.has(id)
  const localOnly = id => source.includes(id) || id >= 90
  const managedCount = ids => ids.reduce((n,id)=>n + asset(id).files.length*(id===0?2:1),0)
  const locations = id => localOnly(id) ? [] : ['绿联 NAS',id===2?'百度网盘':'阿里云盘']
  function purge(emptyBin=false) {
    const scope = emptyBin ? [...S.trash] : selected()
    const safe = scope.filter(id=>!onDisk(id) || S.disk)
    const skipped = scope.filter(id=>!safe.includes(id))
    const last = safe.filter(localOnly)
    const others = safe.length - last.length
    const caption = '彻底删除 '+safe.length+' 项'
    const info = `<p>彻底删除后，无法从回收站或管理快照恢复原件。</p>
      ${safe.length?`<div class="fl-summary">
        ${line('待删除',safe.length+' 项 · '+managedCount(safe)+' 个受管文件')}
        ${line('位置', [safe.some(id=>id===0 || !onDisk(id))?'Mac 本机':'',safe.some(onDisk)?archive:''].filter(Boolean).join('、'))}
        ${others?line('外部副本',others+' 项待核对，本次不删除'):''}
      </div>
      <details class="fl-skipped"><summary>核对删除清单</summary>${files(safe)}</details>`:''}
      ${last.length?`<p class="warn fl-section">${last.length} 项可能只剩最后一份原件 · ${last.map(id=>esc(asset(id).name)).join('、')}</p>`:''}
      ${skipped.length?`<p class="warn fl-section">${archive}离线，无法核对 ${skipped.length} 项。这些素材将留在回收站，请接入后重试。</p>`:''}`
    if (!safe.length) return dialog('暂时无法删除',info,done)
    confirmDeletion(emptyBin?'清空回收站？':'彻底删除所选素材？',info,caption,'我已核对清单，了解此操作无法撤销',()=>{
      const current = safe.filter(id=>S.trash.has(id) && (!onDisk(id) || S.disk))
      current.forEach(id=>{
        S.trash.delete(id)
        S.purged.add(id)
        S.favs.delete(id)
        if (locations(id).length) reminders.unshift({...asset(id),locations:locations(id)})
      })
      checked.clear()
      query = ''
      openReminder = reminders[0]?.id
      draw()
      const pending = current.filter(id=>locations(id).length).length
      const message = '已彻底删除 '+current.length+' 项'+(skipped.length?'，已跳过 '+skipped.length+' 项':'')
      if (pending) toast(message+'，'+pending+' 项有外部副本','核对',external)
      else toast(message)
    })
  }
  let deletion = null
  function confirmDeletion(title,info,button,label,fn) {
    deletion = fn
    dialog(title,`${info}<label class="row fl-confirm"><input class="check" type="checkbox" id="fl-check" onchange="document.getElementById('fl-delete').disabled=!this.checked">${label}</label>`,
      cancel+`<button id="fl-delete" class="btn critical" disabled onclick="Flow.removeConfirmed()">${button}</button>`,525)
  }
  function removeConfirmed() {
    if (!deletion || !document.getElementById('fl-check')?.checked) return
    const fn = deletion
    deletion = null
    closeModal()
    fn()
  }
  function expand(id) { openReminder = openReminder===id ? null : id; draw() }
  const locationFiles = (a,nas) => a.files.filter(ext=>!(a.id===3 && nas && !S.nasFixed && ext==='MOV'))
  const paths = (a,nas) => locationFiles(a,nas).map(ext=>`${nas?'smb://绿联 NAS/照片':a.id===2?'百度网盘/照片':'阿里云盘/照片'}/${a.date.slice(0,4)}/${esc(a.name)}.${ext}`).join('<br>')
  function reminder(a) {
    const open = a.id===openReminder
    return `<section class="fl-copy">
      <button class="row" aria-expanded="${open}" onclick="Flow.expand(${a.id})">
        ${thumb(a.id)}<span class="grow"><strong>${esc(a.name)}</strong><br><span class="sub">${a.locations.join('、')}</span></span>
        <span class="muted">${open?'收起':'核对'}</span>${icon(open?'chevron-up':'chevron-down',15)}
      </button>
      ${open?a.locations.map((loc,index)=>{
        const nas = loc==='绿联 NAS'
        return `<div class="panel fl-location">
          <div class="row">${icon(nas?'server':'cloud')}<h3>${loc}</h3></div>
          <p class="fl-path">${paths(a,nas)}</p>
          ${a.id===3 && nas && !S.nasFixed?'<p class="warn">上次检查缺少实况视频，仅列出找到的文件。</p>':''}
          ${a.id===2 && !nas && !S.cloudChecked?'<p class="warn">上次未核对，请在云盘中确认文件状态。</p>':''}
          <div class="row wrap fl-copy-actions">
            <div class="grow"><strong>关闭提醒</strong><p class="sub">只移除这个位置的提醒，不更改文件。</p></div>
            <button class="btn" onclick="Flow.dismiss(${a.id},${index},true)">保留副本</button>
            <button class="btn" onclick="Flow.dismiss(${a.id},${index},false)">已手动清理</button>
          </div>
          ${nas?`<div class="row wrap fl-copy-actions">
            <div class="grow"><strong>从 NAS 删除</strong><p class="sub">将删除上列 ${locationFiles(a,true).length} 个文件，无法撤销。</p></div>
            <button class="btn danger" onclick="Flow.removeNAS(${a.id})">${icon('trash-2',15)}删除 NAS 副本…</button>
          </div>`:''}
        </div>`
      }).join(''):''}
    </section>`
  }
  function finish(a,loc) {
    a.locations = a.locations.filter(item=>item!==loc)
    if (!a.locations.length) {
      reminders.splice(reminders.indexOf(a),1)
      openReminder = reminders[0]?.id
    }
    draw()
  }
  function dismiss(id,index,keep) {
    const a = reminders.find(item=>item.id===id), loc = a.locations[index]
    ask(keep?'保留副本并关闭提醒？':'已手动清理这个位置？',
      `<p>将移除${loc}中 ${esc(a.name)} 的提醒。在册不会删除或修改外部文件。</p>`,
      '关闭提醒',()=>{ finish(a,loc); toast('已关闭提醒，未更改外部文件') })
  }
  function removeNAS(id) {
    const a = reminders.find(item=>item.id===id)
    confirmDeletion('从绿联 NAS 删除副本？',`<p>已核对文件内容。将从共享目录删除以下 ${locationFiles(a,true).length} 个文件，可能是仅剩的副本。</p><p class="fl-path">${paths(a,true)}</p>`,
      '删除 NAS 副本','我已核对文件路径，了解此操作无法撤销',()=>{
        finish(a,'绿联 NAS')
        toast('已删除绿联 NAS 上的 '+locationFiles(a,true).length+' 个文件')
      })
  }
  function render() {
    return S.page==='trash' ? trashPage() : S.page==='history' ? historyPage() : previewPage()
  }
  return {render,start,inspect,key,toggle,all,options,setMode,flip,allocation,commit,record,retry,viewBatch,withdraw,
    recycle,external,find,restore,purge,removeConfirmed,expand,dismiss,removeNAS}
})()
