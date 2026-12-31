'use strict';
const labels={gallery:'全部素材',favorites:'我的收藏',discover:'发现',cleanup:'智能清理',trash:'回收站',import:'导入预览',history:'导入记录',storage:'存储管理',settings:'设置',welcome:'首次使用',annual:'离线年度清单',files:'普通文件库'}
const events=['gallery','favorites']
let trail=[],forward=[],drawer=false
function side(open){drawer=open;$('shell').classList.toggle('side-open',open)}
function fresh(){return {title:'',ids:null,year:'',query:'',project:-1,selection:false,marked:new Set(),expanded:new Set(),kind:'全部',place:'全部位置',sel:3,open:'nas',anchor:null}}
const G={...fresh(),list:false,info:innerWidth>=1100,showNames:false,density:3,fold:true}
const isGallery=()=>events.includes(S.page)
function snapshot(){return {page:S.page,g:{...G},top:offsets()}}
function offsets(){return [...$('main').querySelectorAll('.scroll')].map(el=>el.scrollTop)}
function travel(back){
 const from=back?trail:forward, to=back?forward:trail
 if(!from.length)return
 const p=from.pop();to.push(snapshot())
 Object.assign(G,p.g);route(p.page,p.top)
}
function route(key,top=[]){
 closeModal();exitPreview(false);side(false);$('toast').hidden=true
 S.page=key;$('shell').classList.toggle('first-run',key==='welcome'||key==='annual');draw(top)
}
function go(key){
 if(!labels[key])return
 trail.push(snapshot());if(trail.length>45)trail.shift()
 forward=[];Object.assign(G,fresh())
 route(key)
}
function browse(title,ids,config={}){
 trail.push(snapshot());forward=[]
 Object.assign(G,fresh(),{title,ids:[...ids],sel:ids[0]},config)
 route('gallery')
}
function yearRoute(y){browse(y+' 年',S.assets.map(a=>a.id),{year:y})}
function openProject(i){const p=S.projects[i];browse(p.name,p.ids,{project:i})}
function projectEditor(ids=[],index=-1){
 const existing=S.projects[index]
 dialog(existing?'编辑项目':'新建项目',`<div class="col"><label for="pname">项目名称</label><input class="input" id="pname" maxlength="40" placeholder="例如，雪山与湖泊" autofocus value="${esc(existing?.name)}"><p class="sub">${ids.length?'将加入 '+ids.length+' 项素材，':''}原件位置保持不变。</p><p class="danger" id="p-error" role="alert"></p></div>`,`<button class="btn" onclick="closeModal()">取消</button><button id="p-save" class="btn primary">${existing?'保存':'创建项目'}</button>`,400)
 $('p-save').onclick=()=>{
  const name=$('pname').value.trim()
  if(!name||S.projects.some((x,i)=>i!==index&&x.name===name)){$('p-error').textContent=name?'已有同名项目，请换个名称。':'请填写项目名称。';return}
  if(existing){existing.name=name;G.title=name}
  else S.projects.push({name,ids:[...ids]})
  closeModal();draw();toast(existing?'已更新项目名称':'已创建「'+name+'」',existing?null:'查看项目',()=>openProject(S.projects.length-1))
 }
 $('pname').onkeydown=e=>{if(e.key==='Enter'&&!e.isComposing)$('p-save').click()}
}
function addToProject(anchor,ids){
 menu(anchor,[...S.projects.map((p,i)=>({label:p.name,icon:'folder',active:ids.every(n=>p.ids.includes(n)),action:()=>{
   const remove=ids.every(n=>p.ids.includes(n))
   p.ids=remove?p.ids.filter(n=>!ids.includes(n)):[...new Set([...p.ids,...ids])]
   if(G.project===i)G.ids=[...p.ids]
   draw();toast(remove?'已从项目移出，原件位置不变':'已加入「'+p.name+'」，原件位置不变')
 }})),null,{label:'新建项目…',icon:'folder-plus',action:()=>projectEditor(ids)}])
}
function libraryMenu(anchor){menu(anchor,[{label:'人生相册',icon:'images',active:S.page!=='files',action:()=>go('gallery')},{label:'普通文件库',icon:'files',active:S.page==='files',action:()=>go('files')},null,{label:'体验首次设置',icon:'monitor',action:()=>go('welcome')}])}
function rail(){
 const all=active()
 const nav=(name,ico,handler,sel,num)=>`<button class="nav-item" ${sel?'aria-current="page"':''} onclick="${handler}">${icon(ico,16)}<span class="elide">${esc(name)}</span>${num==null?'':'<span class="num">'+num+'</span>'}</button>`
 const item=(key,ico,num,handler=`go('${key}')`)=>nav(labels[key],ico,handler,S.page===key&&!G.title,num)
 const files=S.page==='files'
 return `<div class="brand"><img alt="" src="${logo}"><strong>在册</strong><span class="sub">Kept</span></div>
 <button class="lib" onclick="libraryMenu(this)" aria-haspopup="menu">${icon(files?'files':'images',19)}<span class="grow"><span class="libname">${files?'普通文件库':'人生相册'}</span><span class="sub">演示库</span></span>${icon('chevrons-up-down',14)}</button>
 <div class="rail-body">${files?item('files','files')+nav('返回人生相册','arrow-left',"go('gallery')",false):`
 ${item('gallery','layout-grid',all.length)}
 ${item('favorites','heart',all.filter(a=>S.favs.has(a.id)).length)}
 ${item('discover','compass')}
 ${item('cleanup','sparkles')}
 ${item('trash','trash-2',S.trash.size,'Flow.recycle()')}
 <div class="rail-group">拍摄年份</div>
 ${[2026,2025,2024,2023].map(y=>nav(y+' 年','calendar-days',`yearRoute(${y})`,G.year===y,all.filter(a=>a.date.startsWith(y)).length)).join('')}
 <div class="rail-group">项目<button class="iconbtn" aria-label="新建项目" onclick="projectEditor()">${icon('plus',15)}</button></div>
 ${S.projects.map((p,i)=>nav(p.name,'folder',`openProject(${i})`,G.project===i,p.ids.filter(n=>all.some(a=>a.id===n)).length)).join('')}`}</div>
 <div class="rail-bottom">${item('storage','hard-drive')+item('settings','settings-2')}</div>`
}
function theme(){const t=document.documentElement.dataset;t.theme=t.theme==='dark'?'light':'dark';$('theme').innerHTML=icon(t.theme==='dark'?'sun':'moon',17);$('theme').setAttribute('aria-label',t.theme==='dark'?'日间模式':'夜间模式');$('theme').title=$('theme').getAttribute('aria-label')}
function titlebar(){
 const dark=document.documentElement.dataset.theme==='dark'
 return `<button class="iconbtn rail-toggle" onclick="side(true)" aria-label="展开导航">${icon('panel-left',17)}</button><div class="row title-history" style="gap:0"><button class="iconbtn" aria-label="后退" title="后退" ${trail.length?'':'disabled'} onclick="travel(true)">${icon('chevron-left',18)}</button><button aria-label="前进" class="iconbtn" title="前进" ${forward.length?'':'disabled'} onclick="travel(false)">${icon('chevron-right',18)}</button></div>
 ${isGallery()?`<div class="grow shorten"></div><div class="row searchbox">${icon('search',14)}<input type="text" aria-label="搜索素材" placeholder="搜索照片、日期或标签" value="${esc(G.query)}" id="g-search" oninput="searchGallery(this)"><button class="iconbtn" aria-label="清除搜索" ${G.query?'':'hidden'} id="g-clear" onclick="clearQuery()">${icon('circle-x',14)}</button><kbd id="g-shortcut" ${G.query?'hidden':''}>⌘ F</kbd><button class="iconbtn" aria-label="以图搜图" title="以图搜图" onclick="visualSearch()">${icon('image',16)}</button></div>`:
 `<span class="title-context">${S.page==='files'?'普通文件库':S.page==='welcome'?'欢迎使用在册':'人生相册'}　/　演示库</span>`}
 <span class="grow shorten"></span>${isGallery()?'':'<span style="margin-left:auto"></span>'}
 <button class="iconbtn" aria-label="${dark?'日间模式':'夜间模式'}" title="${dark?'日间模式':'夜间模式'}" onclick="theme()" id="theme">${icon(dark?'sun':'moon',17)}</button>
 <span class="sep"></span><button class="btn tool-map" onclick="guide()">${icon('map',15)}原型导览</button>`
}
function draw(scroll){
 dismissMenu()
 const top=Array.isArray(scroll)?scroll:offsets(),sideTop=$('sidebar').querySelector('.rail-body')?.scrollTop||0
 const inSearch=document.activeElement===$('g-search')&&!!$('g-search'),caret=inSearch?$('g-search').selectionStart:null
 $('sidebar').innerHTML=rail();$('sidebar').querySelector('.rail-body').scrollTop=sideTop
 $('titlebar').innerHTML=titlebar()
 const page=S.page
 $('main').innerHTML=isGallery()?gallery():['discover','cleanup'].includes(page)?Smart.render():['history','trash','import'].includes(page)?Flow.render():page==='files'?Files.render():Store.render()
 $('main').querySelectorAll('.scroll').forEach((el,i)=>el.scrollTop=top[i]||0)
 if(inSearch&&$('g-search')){$('g-search').focus();$('g-search').setSelectionRange(caret,caret)}
 if(!$('viewer').hidden)renderViewer()
 for(const id of fieldActions.keys())if(id<fieldId-100&&!document.querySelector('[onclick="fieldActions.get('+id+')(this)"]'))fieldActions.delete(id)
}
const scenes=[
 ['layout-grid','图库与详情','查看实况照片缺少的文件，切换网格和列表。',()=>{G.info=true;G.list=false;go('gallery')}],
 ['expand','大图预览','切换照片、缩放看细节，展开存储位置。',()=>{go('gallery');preview(active().find(a=>a.id===3)?.id??active()[0]?.id)}],
 ['compass','发现','从年度回忆和标签进入照片，原路返回。',()=>go('discover')],
 ['columns-2','智能清理','放大比较压缩版，改选保留项和恢复建议。',()=>Smart.demo('compare')],
 ['import','导入预览','预览文件去向、旧原件迁移和导入结果。',()=>Flow.start('normal')],
 ['trash-2','回收站','恢复素材，确认彻底删除对各位置的影响。',()=>Flow.recycle()],
 ['hard-drive','存储管理','查看容量、离线设备，核对 NAS 与云盘。',()=>go('storage')],
 ['settings-2','存放规则','调整预留空间和保留范围，预览规则变化。',()=>go('settings')],
 ['monitor','首次使用','只用本机或添加移动硬盘，体验初始设置。',()=>go('welcome')],
 ['loader','分析中',null,()=>Smart.demo('running')],
 ['circle-alert','部分分析失败',null,()=>Smart.demo('partial')],
 ['hard-drive','空间不足',null,()=>Flow.start('space')],
 ['file-warning','部分导入成功',null,()=>Flow.start('partial')],
 ['history','撤回与恢复显示',null,()=>go('history')],
 ['server','核对外部副本',null,()=>Flow.external()],
 ['cloud','接入已有备份',null,()=>{go('storage');Store.connect()}],
 ['shield-alert','检查权限异常',null,()=>{go('storage');Store.check(true)}],
 ['archive-restore','恢复管理记录',null,()=>{go('settings');Store.recovery()}],
 ['list-checks','离线年度清单',null,()=>go('annual')],
 ['files','普通文件库',null,()=>go('files')],
 ['folder-plus','创建项目',null,()=>{go('gallery');projectEditor([0,2,3].filter(n=>active().some(a=>a.id===n)))}]
]
function guide(){
 dialog('原型导览',`<p class="muted" style="margin-bottom:16px">体验使用模拟设备和示例照片。重置演示后可重试所有场景，个人文件不受影响。</p><div class="guide-grid">${scenes.slice(0,9).map(([i,t,desc],k)=>`<button class="guide-entry" onclick="scene(${k})"><b class="row"><span class="accent">${icon(i,17)}</span>${t}</b><span class="sub">${desc}</span></button>`).join('')}</div><h3 style="margin:20px 0 6px">更多场景</h3><div class="scenario">${scenes.slice(9).map(([i,t],k)=>`<button class="btn ghost small" onclick="scene(${k+9})">${icon(i,14)}${t}</button>`).join('')}</div>`,`<button class="btn ghost" onclick="shortcuts()">${icon('keyboard')}快捷键</button><span class="grow"></span><button class="btn" onclick="resetDemo()">重置演示</button><button class="btn primary" onclick="closeModal()">完成</button>`,730)
}
function scene(i){closeModal();scenes[i][3]()}
function resetDemo(){ask('重置原型？','将清除这次体验中的模拟操作，恢复初始照片和备份状态。','重置',()=>location.reload())}
function shortcuts(){
 dialog('图库快捷键',[['搜索素材','⌘ F'],['移动焦点','← ↑ ↓ →'],['进入或退出预览','空格'],['显示或隐藏详情','I'],['收藏或取消收藏','F'],['全选可见项','⌘ A'],['放大、缩小、适应窗口','+  −  0'],['返回上一层','Esc']].map(([t,k])=>`<div class="row between" style="min-height:37px">${t}<kbd>${k}</kbd></div>`).join(''),'<button class="btn" onclick="guide()">原型导览</button><button class="btn primary" onclick="closeModal()">完成</button>',390)
}
document.addEventListener('keydown',e=>{
 if(!$('popup').hidden||!$('modal').hidden||e.isComposing)return
 if(drawer){if(e.key==='Escape')side(false);return}
 if(e.target.matches('input,textarea,select,[contenteditable]')){
   if(e.target.id==='g-search'&&e.key==='Escape'){if(G.query)clearQuery();else e.target.blur()}
   return
 }
 if(e.key==='?'&&$('viewer').hidden){shortcuts();return}
 if(e.target.closest('button')&&[' ','Enter'].includes(e.key)&&!e.target.closest('.photo-hit'))return
 if(!$('viewer').hidden){previewKey(e);return}
 if(S.page==='cleanup'&&Smart.key(e))return
 if(isGallery())galleryKey(e)
})
draw([])
