var Files = (() => {
  // Sample paths are independent from the photo library. No filesystem access.
  const mac='/Users/kept/Documents', drive='/Volumes/旅行归档盘'
  const entries=[
    ['山间湖泊摄影集_装帧与印刷规格_封面烫印及内页出血校对_v03.pdf',mac+'/摄影项目/山间湖泊/印前校样','2026-12-22','8.4 MB'],
    ['山间湖泊_入选清单与图片编号.xlsx',mac+'/摄影项目/山间湖泊','2026-12-18','68 KB'],
    ['秋日湖畔_片尾字幕_简体中文.srt',mac+'/摄影项目/山间湖泊/短片','2026-11-12','12 KB'],
    ['京都与东京街拍_展览作品说明与布展顺序_中日双语修订版.pages',drive+'/日本旅行/作品展/展签文案','2025-06-15','2.6 MB'],
    ['富士山南麓_拍摄路线.gpx',drive+'/日本旅行/路线记录','2025-04-12','246 KB'],
    ['海岸漫游_画册与字体授权文件_归档包.zip',drive+'/海岸漫游/交付资料','2024-10-08','256 MB'],
    ['公路旅行札记.md',mac+'/旅行手记/北线公路','2023-07-24','28 KB']
  ].map(([name,folder,date,size],id)=>({
    id,name,folder,date,size,ext:name.split('.').at(-1).toUpperCase(),
    path:folder+'/'+name, external:folder.startsWith(drive)
  }))
  let query='', expanded=0
  const online=file=>!file.external||S.disk
  const filtered=()=>{
    const keys=query.toLowerCase().trim().split(/\s+/)
    return entries.filter(file=>{
      const path=(file.path+' '+file.path.replace(mac,'文稿').replace(drive,'旅行归档盘')+(file.external?'':' MacBook Pro')).toLowerCase()
      return keys.every(key=>path.includes(key))
    })
  }
  function symbol(file){
    const type=file.ext
    return `<span aria-hidden="true" class="fi-icon fi-${type}">${type}</span>`
  }
  function row(file){
    const {name,id,folder,date,size,path,external}=file, open=expanded===id
    const keep=Math.min(9,Math.ceil(name.length/2))
    const source=external?'旅行归档盘':'MacBook Pro'
    return `<div class="fi-item${open?' fi-open':''}">
      <button class="fi-grid fi-main" aria-expanded="${open}" aria-label="${esc(name)}，${source}，${size}" id="fi-row-${id}" onclick="Files.toggle(${id})">
        <span class="row">${symbol(file)}<span class="grow">
          <span class="fi-name" title="${esc(name)}"><span class="elide">${esc(name.slice(0,-keep))}</span><span>${esc(name.slice(-keep))}</span></span>
          <span class="fi-path sub" title="${esc(path)}">${esc(folder.replace(mac,'文稿').replace(drive,'旅行归档盘').split('/').join('  /  '))}</span>
        </span></span>
        <span class="fi-source ${online(file)?'muted':'warn'}">${source}${online(file)?'':' · 离线'}</span>
        <span class="fi-date muted">${date}</span><span class="fi-size muted">${size}</span>
        ${icon(open?'chevron-up':'chevron-down',14)}
      </button>
      ${open?`<div class="fi-detail">
        <div class="fi-meta sub">${source} · ${date} · ${size}</div>
        <div class="fi-fullpath">${esc(path)}</div>
        ${!online(file)?'<p class="warn">旅行归档盘已离线，接入后可定位原文件。</p>':''}
        <div class="row wrap">
          <button class="btn small" onclick="Files.copy(${id})">${icon('copy',14)}复制路径</button>
          <button class="btn small" onclick="Files.reveal(${id})" ${online(file)?'':'disabled'}>${icon('folder-open',14)}模拟定位</button>
        </div>
      </div>`:''}
    </div>`
  }
  function rows(list){
    return list.length?`<div class="fi-grid fi-label sub"><span>文件名与目录</span><span class="fi-source">位置</span><span class="fi-date">修改日期</span><span class="fi-size">大小</span></div>${list.map(row).join('')}`:
      `<div class="fi-empty"><h2>没有匹配的文件</h2><p class="muted">试试更短的文件名或目录名称。</p><button class="btn" onclick="Files.clear()">清除搜索</button></div>`
  }
  function render(){
    const list=filtered()
    return `<div class="page">
      <div class="head"><h1>普通文件库</h1><span id="fi-count" aria-live="polite" class="count">${list.length} 项</span>
        <span class="grow"></span><button class="btn ghost fi-return" onclick="go('gallery')">${icon('images')} 返回人生相册</button>
      </div>
      <div class="bar fi-tools"><span class="fi-tag">${icon('file-search',14)}仅索引</span>
        <span class="muted">记录原文件的位置，不会复制、移动或备份文件。</span>
        <span class="grow"></span>
        <label class="fi-search">${icon('search',15)}
        <input id="fi-search" type="search" value="${esc(query)}" placeholder="搜索文件名或路径" aria-label="搜索文件名或路径" oninput="Files.search(this.value)" onkeydown="if(event.key==='Escape'){event.stopPropagation();Files.clear()}"></label>
      </div>
      <div class="scroll fi-list" id="fi-rows">${rows(list)}</div>
    </div>`
  }
  function search(value){
    query=value
    const list=filtered()
    $('fi-count').textContent=list.length+' 项'
    $('fi-rows').innerHTML=rows(list)
    $('fi-rows').scrollTop=0
  }
  function clear(){
    $('fi-search').value=''
    search('')
    $('fi-search').focus()
  }
  document.addEventListener('keydown',event=>{
    if(S.page!=='files'||!$('modal').hidden||!$('popup').hidden||event.isComposing)return
    if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==='f'){
      event.preventDefault()
      $('fi-search').select()
    }
  })
  function toggle(id){
    expanded=expanded===id?null:id
    $('fi-rows').innerHTML=rows(filtered())
    const el=$('fi-row-'+id)
    el.focus({preventScroll:true})
    el.parentElement.scrollIntoView({block:'nearest'})
  }
  async function copy(id){
    const text=entries[id].path
    try{
      await navigator.clipboard.writeText(text)
      toast('文件路径已复制')
    }catch{
      dialog('复制路径',`<p class="muted">自动复制不可用。已选中完整路径，请按 ⌘C 复制。</p>
      <textarea readonly class="input fi-clipboard" aria-label="完整路径" rows="3">${esc(text)}</textarea>`,'<button class="btn" onclick="closeModal()">完成</button>')
      document.querySelector('.fi-clipboard').select()
    }
  }
  function reveal(id){
    const file=entries[id]
    if(!online(file))return
    dialog('在文件夹中定位',`<div class="row fi-fullpath">${icon('folder',18)}${esc(file.folder)}</div>
      <div class="row fi-selection">${symbol(file)}<span>${esc(file.name)}</span></div>
      <p class="sub">已在模拟目录中选中此文件。未打开访达，也未读取原文件。</p>`,
      '<button class="btn" onclick="closeModal()">完成</button>',530)
  }
  return {render,search,clear,toggle,copy,reveal}
})();
