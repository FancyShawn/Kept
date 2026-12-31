'use strict';
const locs=['全部位置','Mac 本机','旅行归档盘','绿联 NAS','阿里云盘','百度网盘','待核对']
let V=null,previewFocus
function evidence(a){
 const n=a.id,pending=n===2&&!S.cloudChecked,missing=n===3&&!S.nasFixed,limited=noBackup(n)
 const disk={key:'disk',name:'旅行归档盘',ico:'hard-drive',offline:!S.disk}
 const arr=onDisk(n)?[disk]:[{name:'Mac 本机',key:'mac',ico:'laptop'}]
 if(n===0)arr.push(disk)
 if(!limited){
  arr.push({name:n===2?'百度网盘':'阿里云盘',key:'cloud',ico:'cloud',pending})
  if([0,3].includes(n))arr.push({name:'手机备份',key:'phone',ico:'smartphone',skip:true})
  arr.push({name:'绿联 NAS',key:'nas',ico:'server',missing})
 }
 return arr.map(l=>({...l,status:l.missing?'缺实况视频':l.pending?'待核对':l.offline?'离线 · 上次记录':l.skip?'照片和视频齐全':'完整'}))
}
function issue(a){return noBackup(a.id)?'仅存一份':evidence(a).find(l=>l.missing||l.pending)?.status||''}
function filtered(){
 const words=G.query.trim().replace(/^#/,'').toLowerCase().split(/\s+/)
 return active().filter(a=>{
   if(S.page==='favorites'&&!S.favs.has(a.id)||G.ids&&!G.ids.includes(a.id))return false
   if(G.year&&!a.date.startsWith(G.year)||G.kind!=='全部'&&a.kind!==G.kind)return false
   if(G.place==='待核对'?!issue(a):G.place!==locs[0]&&!evidence(a).some(l=>l.name===G.place))return false
   const hay=[a.name,a.date,a.place,...a.tags,a.kind,a.kind==='实况'?'实况照片':'',S.favs.has(a.id)?'收藏':'',...a.files,issue(a)].join(' ').toLowerCase()
   return words.every(q=>hay.includes(q))
 })
}
function displaySet(){
 const all=filtered(),ids=all.map(a=>a.id)
 const groups=ids.filter(id=>copies[id]&&ids.includes(copies[id]))
 const arr=all.filter(a=>!G.fold||G.list||!groups.includes(original(a.id))||original(a.id)===a.id||G.expanded.has(original(a.id)))
 return {arr,all,groups,folded:all.length-arr.length}
}
function chooseFirst(a){
 G.sel=a?.id??null
 G.open=a?(evidence(a).find(l=>l.missing||l.pending)?.key||''):''
}
function visibleSelection(){return displaySet().arr.filter(a=>G.marked.has(a.id)).map(a=>a.id)}
function filterBy(key,value){
 G[key]=value;G.marked=new Set();G.anchor=null
 const arr=displaySet().arr
 if(!arr.some(a=>a.id===G.sel))chooseFirst(arr[0])
 draw([])
}
function searchGallery(input){
 G.query=input.value;G.marked.clear()
 $('g-clear').hidden=!G.query;$('g-shortcut').hidden=!!G.query
 $('main').innerHTML=gallery()
}
function clearQuery(){G.query='';draw([]);$('g-search')?.focus()}
function resetFilter(){G.place=locs[0];G.query='';G.kind='全部';G.marked.clear();draw([])}
function visualSearch(){
 dialog('以图搜图',`<p class="muted">选择一张演示照片，在当前图库里查找同一画面的不同版本。</p><div class="g-picks">${[0,3,14,6].map(id=>`<button onclick="picture(${id})"><img src="${img(id)}" alt="">${asset(id).name}</button>`).join('')}</div><p class="sub">模拟本机分析，不上传图片，也不会导入所选照片。</p>`,'',540)
}
function picture(id){browse('相似画面',[id,copies[id]],{expanded:new Set([id])})}
function locationPicker(btn){
 menu(btn,locs.map((name,i)=>({label:name,active:G.place===name,icon:['layers','laptop','hard-drive','server','cloud','cloud','circle-alert'][i],action:()=>filterBy('place',name)})))
}
function galleryOptions(btn){
 menu(btn,[{label:'显示文件信息',active:G.showNames,action:()=>{G.showNames=!G.showNames;draw()}},{label:'折叠同日相似照片',active:G.fold,disabled:G.list,action:()=>{G.fold=!G.fold;G.expanded.clear();draw()}},null,{label:'以图搜图…',icon:'scan',action:visualSearch},{label:'图库快捷键',icon:'keyboard',action:shortcuts}])
}
function importMenu(btn){menu(btn,[{label:'从文件夹导入',icon:'folder-input',action:()=>Flow.start()},{label:'导入记录',icon:'history',action:()=>go('history')},null,{label:'存放规则',icon:'sliders-horizontal',action:()=>go('settings')}])}
function stack(id){
 if(G.expanded.has(id)){G.expanded.delete(id);if(G.sel===copies[id])chooseFirst(asset(id));G.marked.delete(copies[id])}else G.expanded.add(id)
 draw()
}
function layout(isList){G.list=isList;if(!isList&&G.sel!==null&&original(G.sel)!==G.sel)G.expanded.add(original(G.sel));draw([])}
function toggleInfo(){G.info=!G.info;draw()}
function markMode(enabled){G.selection=enabled;G.marked.clear();G.anchor=G.sel;draw()}
function markAll(mode){
 G.selection=true
 const ids=displaySet().arr.map(a=>a.id)
 G.marked=new Set(mode==='invert'?ids.filter(n=>!G.marked.has(n)):mode==='none'?[]:ids);draw()
}
function mark(id,e){
 if(!G.selection&&(e.metaKey||e.ctrlKey||e.shiftKey)){G.selection=true;if(G.sel!=null)G.marked.add(G.sel)}
 if(G.selection){
   const ids=displaySet().arr.map(a=>a.id),anchor=ids.indexOf(G.anchor??G.sel),target=ids.indexOf(id)
   if(e.shiftKey&&anchor>=0){ids.slice(Math.min(anchor,target),Math.max(anchor,target)+1).forEach(n=>G.marked.add(n))}
   else{if(G.marked.has(id))G.marked.delete(id);else G.marked.add(id);G.anchor=id}
   G.sel=id;draw()
 }else{
   if(e.detail>1){preview(id);return}
   chooseFirst(asset(id));G.anchor=id
   $('main').querySelectorAll('[data-tile]').forEach(el=>{const yes=Number(el.dataset.tile)===id;el.classList.toggle('is-sel',yes);el.querySelector('.photo-hit').setAttribute('aria-pressed',String(yes))})
   const box=$('inspector')
   if(box){box.outerHTML=inspector(asset(id))}
 }
}
function star(id){
 if(S.favs.has(id))S.favs.delete(id);else S.favs.add(id)
 draw()
}
function trashPrompt(ids){
 if(!ids.length)return
 const danger=ids.filter(noBackup).length,fav=ids.filter(id=>S.favs.has(id)).length
 ask(`将${ids.length===1?'「'+asset(ids[0]).name+'」':ids.length+' 项素材'}移入回收站？`,`<div class="g-mini">${ids.slice(0,5).map(n=>`<img src="${img(n)}" alt="">`).join('')}</div><p>原件仍然保留，可在回收站恢复。本次不释放空间。</p>${danger||fav?`<p class="warn" style="margin-top:10px">${[danger&&danger+' 项仅存一份',fav&&fav+' 项已收藏'].filter(Boolean).join('，')}。请再次核对。</p>`:''}`,'移入回收站',()=>{
   const next=V?.ids.filter(id=>!ids.includes(id))||[]
   ids.forEach(n=>S.trash.add(n))
   G.marked.clear();G.selection=false
   if(V){if(next.length){V.ids=next;V.index=Math.min(V.index,next.length-1);setViewer(V.index)}else exitPreview()}
   draw()
   toast(`已移入回收站 ${ids.length} 项，原件仍保留`,'撤销',()=>{ids.forEach(n=>{if(!S.purged.has(n))S.trash.delete(n)});draw()})
 },true)
}
function tileMenu(e,id){
 e.preventDefault()
 menu(e.currentTarget,[{label:'放大预览',icon:'expand',action:()=>preview(id)},{label:S.favs.has(id)?'取消收藏':'收藏',icon:'heart',action:()=>star(id)},{label:'显示详情',icon:'panel-right',action:()=>{G.info=true;chooseFirst(asset(id));draw()}},null,{label:'移入回收站…',icon:'trash-2',danger:true,action:()=>trashPrompt([id])}])
}
function tile(a,grouped){
 const {id,name,size,kind}=a,checked=G.marked.has(id),sel=G.selection?checked:id===G.sel,risk=issue(a),fav=S.favs.has(id)
 const badge=kind==='实况'?icon('orbit',16):kind==='视频'?icon('play',14):''
 const right=G.selection?`<span class="tag-check ${checked?'checked':''}">${checked?icon('check',14):''}</span>`:`<button class="tile-fav ${fav?'yes':''}" title="${fav?'取消收藏':'收藏'}" aria-label="${fav?'取消收藏':'收藏'} ${name}" onclick="star(${id})">${icon('heart',16)}</button>`
 const hit=`class="photo-hit" aria-pressed="${sel}" aria-label="${name}，${kind}，${size}${risk?'，'+risk:''}" onclick="mark(${id},event)" oncontextmenu="tileMenu(event,${id})"`
 if(G.list)return `<div class="g-line ${sel?'is-sel':''}" data-tile="${id}"><button ${hit}>${G.selection?icon(checked?'circle-check':'circle',16):''}<img src="${img(id)}" alt=""><span class="grow elide">${name}</span><span class="muted line-type">${kind}</span><span class="muted line-size">${size}</span><span class="line-risk ${risk?'warn':'muted'}">${risk?icon('circle-alert',14)+' '+risk:'已核对'}</span></button><button class="iconbtn" title="预览" aria-label="预览 ${name}" onclick="preview(${id})">${icon('expand',15)}</button></div>`
 return `<div class="g-tile ${sel?'is-sel':''}" data-tile="${id}"><div class="g-art">
 <button ${hit}><img src="${img(id)}" alt="">${badge?'<span class="tile-kind" title="'+kind+'">'+badge+'</span>':''}
 ${risk?`<span class="tile-risk" title="${risk}">${icon('circle-alert',13)}<span>${risk==='缺实况视频'?'缺视频':risk}</span></span>`:''}
 </button>${right}
 ${grouped?`<button class="tile-count" aria-label="${G.expanded.has(id)?'折叠':'展开'} ${name} 的两个版本" title="${G.expanded.has(id)?'折叠版本':'展开 2 个版本'}" aria-expanded="${G.expanded.has(id)}" onclick="stack(${id})">${icon('copy',13)} 2 ${icon(G.expanded.has(id)?'chevron-up':'chevron-down',11)}</button>`:''}
 </div>${G.showNames?`<div class="tile-caption row"><span class="elide grow">${name}</span><span class="muted">${size}</span></div>`:''}</div>`
}
function toggleLoc(key,viewer){
 const obj=viewer?V:G;obj.open=obj.open===key?'':key
 const old=$('inspector'+(viewer?'-full':'')),y=old.querySelector('.scroll').scrollTop
 old.outerHTML=inspector(asset(viewer?V.ids[V.index]:G.sel),viewer)
 $('inspector'+(viewer?'-full':'')).querySelector('.scroll').scrollTop=y
}
function inspector(a,viewer=false){
 const obj=viewer?V:G
 const id=a.id, fav=S.favs.has(id),rows=evidence(a),only=noBackup(id),projs=S.projects.filter(p=>p.ids.includes(id))
 return `<aside class="g-detail" id="inspector${viewer?'-full':''}" aria-label="素材详情"><div class="row g-detail-head"><h3 class="grow">素材详情</h3>
 <button class="iconbtn ${fav?'loved':''}" onclick="star(${id})" title="${fav?'取消收藏':'收藏'}" aria-label="${fav?'取消收藏':'收藏'}">${icon('heart',17)}</button><button class="iconbtn" onclick="${viewer?'viewerInfo()':'toggleInfo()'}" aria-label="收起详情">${icon('x',16)}</button></div>
 <div class="scroll"><h2 class="g-filename">${a.name}</h2><p class="sub">${a.kind==='实况'?'实况照片':a.kind} · ${a.files.length} 个文件 · ${a.size}</p><p class="sub">${fullDate(a.date)}</p>
 <div class="g-rule row between"><b>存储位置</b><span class="sub">上次校验</span></div>
 ${only?'<p class="warn" style="margin:5px 0 10px">仅存一份，尚无完整备份</p>':''}
 ${rows.map(l=>{
   const warn=l.missing||l.pending,opened=obj.open===l.key
   return `<button class="g-location" aria-expanded="${opened}" onclick="toggleLoc('${l.key}',${viewer})">${icon(l.ico,16)}<span class="grow">${l.name}</span><span class="g-location-status ${warn?'warn':'muted'}">${icon(warn?'circle-alert':l.offline?'clock-3':'check',13)}${l.status}</span>${icon(opened?'chevron-down':'chevron-right',12)}</button>
   ${opened?`<div class="g-evidence">${a.files.map(ext=>{
      const missing=l.missing&&ext==='MOV',optional=l.skip&&ext==='XMP'
      return `<div class="row ${missing?'warn':''}">${icon(ext==='MOV'?'film':ext==='XMP'?'file-text':'image',14)}<span class="grow">${a.name}.${ext}</span><span class="${missing?'':'muted'}">${optional?'不要求':missing?'未找到':l.pending?'待核对':l.offline?'上次完整':'已校验'}</span></div>`
     }).join('')}<div class="g-source">${l.pending?'合存备份有一个位置尚未检查。':l.offline?'设备未接入，显示上次记录。':l.key==='nas'?'完整校验 · '+(S.nasFixed&&id===3?'刚刚':'今天 09:41'):l.key==='cloud'?'完整校验 · '+(id===2?'刚刚':'今天 09:36'):S.imported.has(id)?'导入时已校验 · 今天':'完整校验 · 2026 年 12 月 30 日'}</div></div>`:''}`
 }).join('')}
 ${rows.some(l=>l.missing)?`<button class="link g-assist" onclick="Store.fixNas()">如何补齐实况视频 ${icon('chevron-right',13)}</button>`:rows.some(l=>l.pending)?`<button class="link g-assist" onclick="Store.cloud()">核对云盘备份 ${icon('chevron-right',13)}</button>`:only?`<button class="link g-assist" onclick="go('storage')">查看备份设置 ${icon('chevron-right',13)}</button>`:''}
 <div class="row g-rule between"><b>所属项目</b><button class="iconbtn" aria-label="调整所属项目" onclick="addToProject(this,[${id}])">${icon('plus',16)}</button></div>
 <button class="g-meta row" onclick="addToProject(this,[${id}])">${icon('folder',15)}<span class="grow elide">${esc(projs.map(p=>p.name).join('、')||'加入项目')}</span>${icon('chevron-down',14)}</button>
 <div class="g-rule"><b>自动标签</b><div class="g-tags">${a.tags.map(t=>`<button onclick="tagRoute('${t}')">${t}</button>`).join('')}</div></div></div>
 <div class="g-trash"><button class="btn ghost" onclick="trashPrompt([${id}])">${icon('trash-2',15)}移入回收站…</button></div></aside>`
}
function tagRoute(tag){browse(tag,active().filter(a=>a.tags.includes(tag)).map(a=>a.id))}
function gallery(){
 const {arr,all,folded,groups}=displaySet()
 if(!arr.some(a=>a.id===G.sel))chooseFirst(arr[0])
 const selection=visibleSelection(),sel=G.selection,ids=arr.map(a=>a.id)
 const days=new Map()
 arr.forEach(a=>{const key=a.date+a.place;if(!days.has(key))days.set(key,[]);days.get(key).push(a)})
 const info=G.info&&!sel&&arr.length
 const title=G.title||labels[S.page]
 const back=G.title&&trail.length?`<button class="link" onclick="travel(true)">${icon('chevron-left',14)}返回${esc(labels[trail.at(-1).page])}</button>`:''
 const filtered=G.query||G.place!==locs[0]||G.kind!=='全部'
 return `<div class="g-work ${info?'with-info':''}"><div class="page g-grid">
 <div class="head"><h1 class="elide" title="${esc(title)}">${esc(title)}</h1><span class="count">${all.length}</span>${G.project>=0?`<button class="iconbtn" aria-label="编辑项目" onclick="projectEditor([],G.project)">${icon('pencil-line')}</button>`:''}<div class="grow"></div>
 ${sel?`<span class="muted">已选 ${selection.length} 项</span><button class="btn primary" onclick="markMode(false)">完成</button>`:`<button class="btn" onclick="markMode(true)" ${arr.length?'':'disabled'}>${icon('circle-check',15)}选择</button><div class="split-import"><button onclick="Flow.start()">${icon('import',16)}导入</button><button aria-label="更多导入操作" onclick="importMenu(this)">${icon('chevron-down',14)}</button></div>`}</div>
 <div class="bar"><div class="seg" role="group" aria-label="素材类型">${['全部','照片','实况','视频'].map(k=>`<button aria-pressed="${G.kind===k}" onclick="filterBy('kind','${k}')">${k}</button>`).join('')}</div><span class="grow"></span>
 <button class="btn ghost small ${G.place===locs[0]?'muted':'accent'}" onclick="locationPicker(this)">${G.place} ${icon('chevron-down',13)}</button><div class="seg g-modes">${['layout-grid','list'].map((k,i)=>`<button title="${i?'列表':'网格'}" aria-label="${i?'列表视图':'网格视图'}" aria-pressed="${!!i===G.list}" onclick="layout(${!!i})">${icon(k,16)}</button>`).join('')}</div>
 <button class="iconbtn" aria-label="显示选项" title="显示选项" onclick="galleryOptions(this)">${icon('sliders-horizontal',16)}</button>${sel?'':`<button class="iconbtn" aria-label="显示素材详情" aria-pressed="${!!info}" title="素材详情 (I)" onclick="toggleInfo()" ${arr.length?'':'disabled'}>${icon('panel-right',17)}</button>`}</div>
 ${back||filtered?`<div class="g-scope row wrap">${back}${G.query?`<button onclick="clearQuery()">${esc(G.query)} ${icon('x',12)}</button>`:''}${G.kind!=='全部'?`<button onclick="filterBy('kind','全部')">${G.kind} ${icon('x',12)}</button>`:''}${G.place!==locs[0]?`<button onclick="filterBy('place','全部位置')">${G.place} ${icon('x',12)}</button>`:''}</div>`:''}
 <div class="scroll gallery-scroll" id="g-scroll">${[...days.values()].map(items=>`<section><div class="row g-date"><h3>${fullDate(items[0].date)}</h3><span class="muted">${icon('map-pin',13)} ${items[0].place}</span><span class="sub" style="margin-left:auto">${items.length} 项</span></div><div class="${G.list?'g-list':'photos'}" style="--columns:${G.density}">${items.map(a=>tile(a,G.fold&&groups.includes(a.id))).join('')}</div></section>`).join('')||
 `<div class="g-empty">${icon(filtered?'search-x':'images',34)}<h2>${filtered?'没有符合条件的素材':G.project>=0?'项目还没有素材':S.page==='favorites'?'还没有收藏':'这里还没有素材'}</h2><button class="btn" onclick="${filtered?'resetFilter()':G.ids||S.page==='favorites'?"go('gallery')":'Flow.start()'}">${filtered?'清除筛选':G.ids||S.page==='favorites'?'查看全部素材':'导入照片'}</button></div>`}</div>
 <div class="foot">${sel?`<button class="btn small ghost" onclick="markAll('${selection.length===arr.length?'none':'all'}')">${selection.length===arr.length?'取消全选':folded?'全选可见项':'全选'}</button><button class="btn small ghost" onclick="markAll('invert')">反选</button><span class="grow"></span><button class="btn" onclick="addToProject(this,visibleSelection())" ${selection.length?'':'disabled'}>加入项目</button><button class="btn danger" onclick="trashPrompt(visibleSelection())" ${selection.length?'':'disabled'}>移入回收站…</button>`:
 `<span class="sub">${arr.length} 项可见</span>${groups.length&&!G.list?`<button class="g-fold" onclick="foldAll()">${icon('layers-2',14)} ${folded?'已折叠 '+folded+' 组':'折叠相似照片'}</button>`:''}<span class="grow"></span>${G.list?'':`<div class="row g-scale"><button class="iconbtn" title="缩小" onclick="density(1)" ${G.density>=6?'disabled':''}>${icon('minus',15)}</button><input type="range" aria-label="缩略图大小" min="2" max="6" value="${8-G.density}" oninput="setDensity(8-this.value)"><button class="iconbtn" title="放大" onclick="density(-1)" ${G.density<=2?'disabled':''}>${icon('plus',15)}</button></div>`}`}</div></div>${info?inspector(asset(G.sel)):''}</div>`
}
function foldAll(){
 const {folded}=displaySet();G.fold=!folded;G.expanded.clear();draw()
}
function density(delta){setDensity(Math.max(2,Math.min(6,G.density+delta)));draw()}
function setDensity(v){G.density=v;document.querySelectorAll('.photos').forEach(el=>el.style.setProperty('--columns',v));const box=document.querySelector('.g-scale');if(box){box.querySelector('input').value=8-v;box.firstElementChild.disabled=v>=6;box.lastElementChild.disabled=v<=2}}
function galleryKey(e){
 const k=e.key.toLowerCase()
 if(e.ctrlKey||e.metaKey){
   if(k==='f'){e.preventDefault();$('g-search')?.select()}
   if(k==='a'){e.preventDefault();markAll('all')}
   return
 }
 const {arr}=displaySet()
 if(k==='escape'){if(G.selection)markMode(false);else if(G.query)clearQuery();else if(G.info)toggleInfo();else if(G.title)travel(true);return}
 if(!arr.length)return
 if(k==='i'&&!G.selection){toggleInfo();return}
 const current=Number(e.target.closest('[data-tile]')?.dataset.tile??G.sel)
 if(k==='f'){star(current);return}
 if(k===' '||k==='enter'){e.preventDefault();preview(current);return}
 if(!k.startsWith('arrow'))return
 e.preventDefault()
 const index=arr.findIndex(a=>a.id===current)
 const cols=G.list?1:getComputedStyle(document.querySelector('.photos')).gridTemplateColumns.split(' ').length
 const step=({arrowleft:-1,arrowright:1,arrowdown:cols,arrowup:-cols})[k]
 const a=arr[Math.min(arr.length-1,Math.max(0,index+step))]
 if(G.selection&&e.shiftKey)mark(a.id,e)
 else {chooseFirst(a);draw()}
 const target=document.querySelector('[data-tile="'+a.id+'"] .photo-hit')
 target?.focus({preventScroll:true});target?.scrollIntoView({block:'nearest'})
}
