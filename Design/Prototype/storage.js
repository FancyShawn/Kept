var Store = (()=>{
let years=3,months=6,d,first,extra='',removed='',checked=false,year=2026,dir='',saved=false
const current=()=>({years,months,disk:S.allocate,reserve:S.reserve})
const range=y=>y===0?'全部年份':y===1?'2026 年':`${2027-y}–2026 年`
const list=()=>active().filter(a=>!noBackup(a.id))
const nas=()=>!S.nasFixed&&list().some(a=>a.id===3)
const pending=()=>!S.cloudChecked&&list().some(a=>a.id===2)
const photo=id=>`<img class="st-photo" alt="" src="${img(id)}">`
const btn=(t,fn,style='btn')=>`<button class="${style}" onclick="Store.${fn}">${t}</button>`
const cancel='<button class="btn ghost" onclick="closeModal()">取消</button>'
const done='<button class="btn" onclick="closeModal()">完成</button>'
const line=(x,y)=>`<div class="st-line"><span>${x}</span><div>${y}</div></div>`
const group=x=>`<div class="panel st-group">${x}</div>`
const section=(x,y='')=>`<div class="st-section"><h2>${x}</h2>${y}</div>`
const pop=(title,body,foot=done)=>dialog(title,`<div class="st-stack">${body}</div>`,foot)
const ids=ext=>active().filter(a=>ext?[0,22,24].includes(a.id)||S.moves.has(a.id):![22,24].includes(a.id)&&!S.moves.has(a.id)).map(a=>a.id)
function capacity(ext,reserve=S.reserve){
  return `<div class="st-meter"><div class="row between"><span>已用 ${ext?'740 / 2000':'384 / 512'} GB</span><span class="${!ext&&reserve>128?'warn':'muted'}">可用 ${ext?1260:128} GB</span></div><div class="st-track"><span style="width:${ext?37:75}%"></span></div></div>`
}
function device(ext,c){
  const {disk,reserve}=c||S
  const art=ext?'<span class="st-drive"></span>':`<span class="st-laptop">${photo(6)}</span>`
  const name=ext?'旅行归档盘':'MacBook Pro'
  let hint=ext?S.disk?(S.allocate?'移动硬盘 · 已接入':'已接入 · 已停止分配新素材'):'离线 · 已有预览仍可浏览':`本机 · 预计还可存入 ${Math.max(0,128-reserve)} GB`
  if(c&&ext&&disk!==S.allocate)hint=disk?'待恢复分配':'待停止分配 · 已有原件仍保留'
  return `<div class="st-device">${art}<div class="st-title"><h3>${name}</h3><p class="sub">${hint}</p></div>
  ${ext&&!S.disk?'<span class="grow"></span>':capacity(ext,reserve)}
  ${!c?`<button class="iconbtn muted" aria-label="查看${name}详情" onclick="Store.details(${ext})">${icon('chevron-right')}</button>`:ext?btn(disk!==S.allocate?'撤销':disk?'停止分配新素材':'恢复分配新素材',`change('disk',${!disk})`,'btn small'):''}</div>`
}
function details(ext){
  pop(ext?'旅行归档盘':'MacBook Pro',(ext&&!S.disk?'<p>设备离线，仍可浏览已有预览。</p>':capacity(ext))+group(line('图库素材',ids(ext).length+' 项')+line('图库包',ext?'旅行归档盘/default.keptlib':'~/Pictures/default.keptlib')+
  (ext?line('上次核对',checked&&S.disk?'刚刚':'12 月 28 日 16:25'):line('本机预留',S.reserve+' GB')+line('预计还可存入',Math.max(0,128-S.reserve)+' GB'))),
  (ext?btn(S.disk?'模拟断开':'模拟接入','toggle()'):'<button class="btn" onclick="go(\'settings\')">存放规则</button>')+btn('查看素材',`browseDisk(${ext})`,'btn primary'))
}
function toggle(){
  S.disk=!S.disk;checked=false
  if(first)first.disk=S.disk&&S.allocate
  closeModal();draw();toast(S.disk?'旅行归档盘已接入':'旅行归档盘离线，已有预览仍可浏览')
}
function browseDisk(ext){closeModal();browse(ext?'旅行归档盘':'MacBook Pro',ids(ext))}
function backup(i){
  const n=list().length, issue=[nas(),pending(),false][i]
  const summary=[`原件校验 · ${S.nasFixed?'刚刚':'今天 09:41'}`,`已检查 ${S.cloudChecked?2:1} / 2 个位置 · 合存一份`,'2025 年 · 仅核对文件名和大小'][i]
  const state=issue?i?'1 项待核对':'1 项缺实况视频':i===2?'清单匹配':`已校验 ${n} 项`
  return `<div class="st-device"><span class="st-symbol">${icon(['server','cloud','folder'][i],22)}</span>
  <div class="st-title"><h3>${['绿联 NAS','阿里云盘 + 百度网盘',extra][i]}</h3><p class="sub">${summary}</p></div>
  ${btn(icon(issue?'circle-alert':i===2?'file-text':'check',15)+state+icon('chevron-right',14),['fixNas()','cloud()','extraDetails()'][i],'st-status '+(issue?'warn':'muted'))}</div>`
}
function storage(){
  const issues=[...(nas()?[3]:[]),...(pending()?[2]:[])]
  return `<div class="page"><div class="head"><h1>存储管理</h1><span class="grow"></span>
  ${btn(icon('shield-check')+'存储检查','check()')}<button class="btn" onclick="go('settings')">${icon('sliders-horizontal')}存储设置</button></div>
  <div class="scroll st-area">
  ${S.reserve>128?`<div class="st-note row">本机可用空间低于预留值 ${S.reserve-128} GB，预计还可存入 0 GB。<button class="link" onclick="go('settings')">调整规则</button></div>`:''}
  ${issues.length?`<div class="st-note row"><span class="st-photos">${issues.map(photo).join('')}</span><div class="grow"><h3>${issues.length} 项备份需要核对</h3>
  <p class="sub">${[nas()?'NAS 缺少 1 个实况视频':'',pending()?'网盘有 1 项待核对':''].filter(Boolean).join(' · ')}。本机原件完整。</p></div>${btn('查看详情 '+icon('chevron-right',14),nas()?'fixNas()':'cloud()','btn small')}</div>`:''}
  ${section('日常存储',`<span class="sub">${range(years)}</span>`)}${group(device(false)+device(true))}
  ${section('备份','<span class="grow"></span>'+(removed?btn('撤销移除','undo()','link'):'')+(!extra?btn(icon('plus',15)+'接入已有备份','connect()','link'):''))}
  ${group(backup(0)+backup(1)+(extra?backup(2):''))}
  <div class="st-caption row wrap"><span class="grow">合存位置按素材去重。离线时保留上次记录。 ${active().some(a=>noBackup(a.id))?'<button class="link" onclick="Store.single()">仅存一份 '+active().filter(a=>noBackup(a.id)).length+' 项</button>':''}</span>
  <button class="link" onclick="go('annual')">离线年度清单 ${icon('arrow-up-right',14)}</button></div></div></div>`
}
function fixNas(){
  const a=asset(3)
  pop('绿联 NAS',nas()?`<div class="row">${photo(3)}<div><h3>${esc(a.name)}</h3><p class="sub">${esc(a.date)} · 实况照片 · 本机原件完整</p></div></div>
  ${group(a.files.map(t=>line(esc(a.name+'.'+t),t==='MOV'?'<span class="warn">未找到</span>':'已校验')).join(''))}
  <p>在访达中把本机的 ${esc(a.name)}.MOV 复制到 NAS 上同名照片所在的目录。遇到同名文件时请先核对，避免覆盖。</p><p class="sub">仅模拟手动补齐后重新校验，不读写真实文件。</p>`:`上次校验通过，范围内的 ${list().length} 项原件齐全。`,
  nas()?cancel+btn('模拟补齐并重新校验','verify(true)','btn primary'):done)
}
function cloud(){
  const n=Number(list().some(a=>a.id===2))
  pop('合存备份',`<div><h2>已检查 ${S.cloudChecked?2:1} / 2 个位置</h2><p class="sub">两个位置合存一份，重复素材只计一次。</p></div>
  ${group(line('阿里云盘',`原件校验 · ${list().length-n} 项 · 今天 09:36`)+line('百度网盘',S.cloudChecked?`原件校验 · ${n} 项 · 刚刚`:'<span class="warn">尚未检查</span>'))}
  ${pending()?`<div class="row">${photo(2)}<div><h3>${esc(asset(2).name)}</h3><p class="sub">本机原件完整，百度网盘的副本待核对。</p></div></div>`:`已校验 ${list().length} 项。`}
  <p class="sub">仅模拟检查现有文件，不会登录网盘或上传照片。</p>`,S.cloudChecked?done:cancel+btn('核对百度网盘','verify(false)','btn primary'))
}
function verify(isNas){
  if(isNas)S.nasFixed=true
  else S.cloudChecked=true
  closeModal();draw()
  const next=nas()?fixNas:pending()?cloud:null
  const msg=isNas?'NAS 的实况视频已补齐，校验通过':'两个网盘均已核对，合存副本完整'
  if(next)toast(msg,'核对下一项',next)
  else toast(msg)
}
const names=['家庭 NAS','归档网盘','本地备份目录']
function connect(){
  if(extra)return extraDetails()
  pop('接入已有备份',`<p>在册核对已有文件，不会自动上传。</p>${group(names.map((x,i)=>btn(icon(['server','cloud','folder'][i],19)+`<span class="grow">${x}</span>`+icon('chevron-right'),`attach(${i})`,'st-option')).join(''))}<p class="sub">使用 2025 年模拟清单，不访问真实设备。</p>`,cancel)
}
function attach(i){extra=names[i];removed='';closeModal();draw();extraDetails()}
function extraDetails(){
  pop(extra,`<h3>2025 年 · ${list().filter(a=>a.date.startsWith('2025')).length} 项清单匹配</h3><p>仅比对文件名和大小，尚未校验文件内容。</p>`,btn('移除备份记录…','remove()','btn danger')+'<span class="grow"></span>'+done)
}
function remove(){
  pop('移除备份记录？',`<p>将从在册移除「${extra}」的清单记录。原文件仍保留，图库中的照片不受影响。可撤销最近一次移除。</p>
  <label>请输入确认码 <strong>329267</strong><input class="input st-code" inputmode="numeric" maxlength="6" autocomplete="off" oninput="Store.code(this.value)"></label><div id="st-error" class="danger" aria-live="polite"></div>`,cancel+'<button class="btn critical" id="st-remove" disabled onclick="Store.detach()">移除备份记录</button>')
}
function code(v){
  document.getElementById('st-remove').disabled=v!=='329267'
  document.getElementById('st-error').textContent=v.length===6&&v!=='329267'?'确认码不匹配，请重新输入。':''
}
function detach(){
  if(document.getElementById('st-remove').disabled)return
  removed=extra;extra='';closeModal();draw();toast('备份记录已移除，原文件仍保留','撤销移除',undo)
}
function undo(){if(removed){extra=removed;removed='';draw();toast('已恢复备份记录')}}

let expanded=false
const summary=c=>`近${c.months===6?'半年':'一年'}优先留在 Mac。${range(c.years)}的原件由${c.disk?' Mac 和移动硬盘合计':' Mac '}保留一份。`
function rules(c){
  const choice=(label,key,opts)=>field(label,c[key],opts,v=>change(key,v))
  return group(
    line('优先留在本机',`<div class="seg" role="group" aria-label="优先留在本机">${[6,12].map(n=>`<button aria-pressed="${c.months===n}" onclick="Store.change('months',${n})">${n===6?'最近半年':'最近一年'}</button>`).join('')}</div>`)+
    line('本机预留空间',choice('本机预留空间','reserve',[0,10,20,50,80,100,150,200].map(n=>[n,n?n+' GB':'不额外预留'])))+
    line('保留范围',choice('保留范围','years',[[0,'全部年份'],...[1,2,3,5,10].map(y=>[y,`近 ${y} 个自然年`])]))
  )+`<div class="st-caption" aria-live="polite">${summary(c)}调整范围不会自动删除文件。</div>`+
    (c.reserve>128?`<div class="st-note">本机可用空间低于预留值 ${c.reserve-128} GB，预计还可存入 0 GB。请调低预留值或释放本机空间。</div>`:'')
}
function change(key,v){
  const c=S.page==='welcome'?first:d
  c[key]=v;draw()
}
function settings(){
  d??=current()
  const dirty=Object.keys(d).filter(k=>d[k]!==current()[k]).length
  return `<div class="page"><div class="head"><h1>存储设置</h1><span class="grow"></span>
  <button class="btn ghost" onclick="go('storage')">存储管理 ${icon('arrow-right',15)}</button></div>
  <div class="scroll st-area"><div class="st-inner">
  ${section('日常存储')}<div class="st-rule-devices">${group(device(false,d)+device(true,d))}</div>
  ${section('存放规则')}${rules(d)}
  ${section('图库维护')}${group(line('检查原件和设备连接',btn('存储检查','check()','btn small'))+
  line('找回项目、标签和位置记录',btn('恢复管理快照…','recovery()','btn small')))}
  </div></div>
  ${dirty?`<div class="foot"><span class="grow">${dirty} 项更改待保存</span>${btn('撤销','discard()','btn ghost')}${btn('保存更改','save()','btn primary')}</div>`:''}
  </div>`
}
function apply(c){
  if(S.allocate!==c.disk) checked=false
  S.allocate=c.disk;S.reserve=c.reserve;years=c.years;months=c.months
  d=undefined
}
function save(){
  if(!d)return
  const prev=current()
  apply(d);draw();toast('存放规则已更新，已有文件未改动','撤销',()=>{apply(prev);draw()})
}
function discard(){d=current();draw()}
function welcome(){
  first??={...current(),disk:false}
  return `<div class="page"><div class="scroll st-area"><div class="st-welcome">
    <img class="st-mark" src="${logo}" alt="">
    <h1>原件存在哪里？</h1>
    <p class="muted">从这台 Mac 开始，之后也可以添加移动硬盘。</p>
    ${group(device(false,first)+line('旅行归档盘',btn(first.disk?'取消添加':'添加移动硬盘',`change('disk',${!first.disk})`,'btn small')))}
    ${first.disk?'<p class="sub">开始后将在旅行归档盘根目录创建或识别 default.keptlib 图库包。</p>':''}
    ${btn('调整存放规则'+icon(expanded?'chevron-up':'chevron-down',15),'expand()','link')}
    ${expanded?rules(first):`<p class="muted">${summary(first)}本机预留 ${first.reserve} GB。</p>`}
    <div class="row wrap end"><button class="btn ghost" onclick="go('gallery')">体验演示库</button>${btn(first.disk?'使用 Mac 和移动硬盘':'先用这台 Mac','begin()','btn primary')}</div>
    <p class="sub">此处仅预览首次使用流程，不会在设备上创建文件。</p>
  </div></div></div>`
}
function begin(){if(first.disk)S.disk=true;apply(first);go('gallery');toast('已应用模拟存放规则，没有创建真实图库。')}
function check(failed=false){
  checked=!failed
  pop('存储检查',`<h3>${failed?'旅行归档盘读取失败':S.disk?'设备检查完成':'本机检查完成，1 台设备离线'}</h3>`+
    group(line('MacBook Pro',ids(false).length+' 项原件可读')+line('旅行归档盘',failed?'<span class="danger">没有读取权限</span>':S.disk?ids(true).length+' 项原件可读':'<span class="warn">未检查 · 离线</span>'))+
    `<p>${failed?'本机检查结果已保留，硬盘文件未改动。请在系统设置中允许访问移动硬盘后重试。':S.disk?'已检查日常存储的原件。备份位置需要单独核对，未自动连接 NAS 或网盘。':'接入旅行归档盘后再检查。离线期间仍可浏览已保存的预览。'}</p>`,
    failed?cancel+btn('模拟授权并重试','check()','btn primary'):S.disk?btn('模拟读取失败','check(true)','btn ghost')+done:btn('模拟接入并重试','retry()','btn primary'))
}
function retry(){S.disk=true;draw();check()}
function recovery(){
  pop('恢复管理快照',`<p>可以恢复项目、标签和位置记录。<strong>快照无法恢复已删除的原件。</strong></p>
    ${group(line('最近快照','2026 年 12 月 30 日 21:35')+line('范围','人生相册 · 管理记录'))}
    <p class="sub">恢复前会保留当前记录，之后仍可撤销。本次仅演示流程。</p>`,cancel+btn('模拟恢复记录','restore()','btn primary'))
}
function restore(){
  pop('管理记录已恢复','<p>已模拟恢复 12 月 30 日的项目、标签和位置记录。磁盘上的原件保持不变。</p>',btn('撤销本次恢复','undoRestore()','btn ghost')+done)
}
function undoRestore(){closeModal();toast('已返回恢复前的管理记录')}
function pickDir(el){
  menu(el,[{label:`照片归档 / ${year} 年`,icon:'folder',action:()=>choose('ok')},{label:'受限目录 · 模拟权限不足',icon:'folder-lock',action:()=>choose('blocked')}])
}
function choose(path){dir=path;saved=false;draw()}
function annual(){
  const n=2026-year, total=[146,238,184,97][n], size=['1.24','2.18','1.63','0.85'][n]
  return `<div class="page"><div class="scroll st-area"><div class="st-welcome">
    <h1>离线年度清单</h1>
    <p class="muted">在备份端选择完整的年份目录。文件名、相对路径和大小只在本机处理，不会上传照片。</p>
    ${group(line('核对年份',field('核对年份',year,[2026,2025,2024,2023].map(y=>[y,y+' 年']),v=>{year=v;choose('')}))+
    line('备份目录',`<button class="btn" onclick="Store.pickDir(this)">${icon('folder',15)}${dir==='ok'?'照片归档 / '+year:dir?'重新选择…':'选择目录…'}</button>`))}
    ${dir==='blocked'?'<p class="danger" role="alert">受限目录没有读取权限，未生成清单。请重新选择可读取的年份目录。</p>':dir==='ok'?`
    <div class="st-note row wrap"><div class="grow"><h3>${year} 年 · ${total} 个文件 · ${size} GB</h3><p class="sub">${saved?`已模拟保存 在册-目标清单-${year}.json`:'照片、视频与 XMP 文件'}</p></div>
    ${saved?'<button class="btn" onclick="go(\'storage\')">返回存储管理</button>':btn('保存 JSON 清单','saveFile()','btn primary')}</div>
    <p>在 Mac 上打开对应备份位置，选择「手动同步」并导入目标清单。</p>`:''}
    <p class="sub">清单匹配只核对文件名与大小，无法证明内容完整。清单含相对路径，请妥善保管。演示使用模拟目录，不会读写真实文件。</p>
  </div></div></div>`
}
function render(){return ({welcome,annual,settings,storage}[S.page]||storage)()}
return {render,single(){browse('仅存一份',active().filter(a=>noBackup(a.id)).map(a=>a.id))},fixNas,cloud,verify,connect,attach,extraDetails,remove,code,detach,undo,details,toggle,browseDisk,check,retry,recovery,restore,undoRestore,change,discard,save,pickDir,begin,expand(){expanded=!expanded;draw()},saveFile(){saved=true;draw()}}
})();
