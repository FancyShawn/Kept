'use strict';
const $=id=>document.getElementById(id)
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))
function icon(key,size=16){
  if(!symbols[key])console.warn('Unknown icon',key)
  return `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">${symbols[key]||symbols['circle']||''}</svg>`
}
const media=window.keptMedia||{}
const logo=media.logo||'../../Brand/KeptMark.png'
const urls={}
function img(n){
 if(!media.photos)return '../../Resources/Samples/'+n+'.jpg'
 if(!urls[n]){
   if(!media.photos[n]){console.warn('Missing sample',n);return ''}
   const bytes=Uint8Array.from(atob(media.photos[n].split(',')[1]),c=>c.charCodeAt(0))
   urls[n]=URL.createObjectURL(new Blob([bytes],{type:'image/jpeg'}))
 }
 return urls[n]
}
const S={page:'gallery',reserve:50,disk:true,allocate:true,nasFixed:false,cloudChecked:false,favs:new Set([2,13,9,18]),trash:new Set([31,32,33]),purged:new Set(),hidden:new Set([30,34,35,36]),imported:new Set(),moves:new Set(),assets:[], projects:[{name:'山海纪行',ids:[0,3,4,6,9,10,13,19]},{name:'城市漫步',ids:[12,14,15,16,17]}]}
const copies={0:90,3:92,14:93,6:94}
const original=id=>Number(Object.keys(copies).find(n=>copies[n]===id)??id)
const asset=id=>S.assets.find(a=>a.id===Number(id))
const active=()=>S.assets.filter(a=>![S.trash,S.hidden,S.purged].some(group=>group.has(a.id))).sort((a,b)=>b.date.localeCompare(a.date))
const onDisk=id=>S.moves.has(id)||[22,24].includes(id)
const noBackup=id=>[90,92,93,94,30,34,35,36].includes(id)
const fullDate=d=>d.split('-').map((v,i)=>Number(v)+[' 年',' 月',' 日'][i]).join(' ')
const model=[
  ['2026-10-04','山间湖泊',[0,2,3,4,1,5],['湖泊 小屋 森林','木船 湖泊 山峰','雪山 山峰 云层','森林 河流','草地 山峰 云层','夜空 山峰 星空']],
  ['2025-04-12','日本旅行',[12,13,14,15,16,17],['京都 街道 建筑','富士山 樱花 雪山','东京 城市 高楼','东京 街道 夜景','街道 建筑','小巷 雨天 京都']],
  ['2024-08-23','海岸漫游',[6,7,8,9,29,28],['海边 沙滩 日落','海边 日落 海浪','海浪 沙滩','海浪 海边','沙滩 海边 椰树','地图 旅行']],
  ['2023-07-19','公路旅行',[10,11,18,19,22,24],['山峰 日出','日出 树木','草地 山谷','山峰 公路','森林 树木','山峰 日落']],
  ['2026-11-09','相机导入',[30,34,35,36],['山峰 湖泊 木船','猫 宠物','猫 宠物','猫 宠物']],
  ['2026-01-18','冬日散步',[31,32,33],['动物 山峰','猫 宠物','猫 宠物']]
]
for(const [date,place,ids,tags] of model){
 ids.forEach((id,i)=>{
   const kind=[0,3,13,15,6,9,22].includes(id)?'实况':[1,29,18].includes(id)?'视频':'照片'
   const names={0:8532,2:8515,3:8464,1:8498,4:8481,5:8447,14:6173,30:9110,34:9111,35:9112,36:9113}
   const sizes={0:'8.5 MB',2:'3.9 MB',3:'9 MB',1:'137 MB',4:'4.1 MB',14:'4.8 MB',30:'4.6 MB',34:'3.4 MB',35:'5.2 MB',36:'4.1 MB'}
   const name='IMG_'+(names[id]||8157-31*id)
   const ext=kind==='实况'?['HEIC','MOV','XMP']:kind==='视频'?['MOV']:[id%2||id===2||id===14||id>=30?'JPG':'HEIC']
   const size=sizes[id]||((kind==='实况'?8.4:kind==='视频'?75:3.2)+id*.09).toFixed(1)+' MB'
   const a={id,name,size,kind,files:ext,date,place,tags:tags[i].split(' ')}
   S.assets.push(a)
   if(copies[id])S.assets.push({...a,id:copies[id],kind:'照片',name:name+'_压缩版',files:['JPG'],size:({90:'9 KB',92:'10 KB',93:'9 KB',94:'6 KB'})[copies[id]]})
 })
}
let toastTimer,modalFocus,popFocus,popActions=[]
function toast(message,label,callback){
 const box=$('toast')
 clearTimeout(toastTimer)
 box.innerHTML=`<span>${esc(message)}</span>${label?'<button class="link">'+esc(label)+'</button>':''}`
 box.hidden=false
 if(label)box.querySelector('button').onclick=()=>{box.hidden=true;callback?.()}
 toastTimer=setTimeout(()=>box.hidden=true,label?6200:2900)
}
function closeModal(){
 dismissMenu()
 $('modal').hidden=true
 $('modal').innerHTML=''
 $('window').inert=false
 if(modalFocus?.isConnected)modalFocus.focus({preventScroll:true})
 modalFocus=null
}
function dialog(title,body,footer='',width=480){
 dismissMenu()
 if($('modal').hidden)modalFocus=document.activeElement
 $('modal').hidden=false
 $('modal').innerHTML=`<section role="dialog" class="sheet" style="--w:${Number(width)||480}px" aria-labelledby="sheet-title" aria-modal="true"><div class="sheet-top row"><h2 id="sheet-title" class="grow">${esc(title)}</h2><button aria-label="关闭对话框" class="iconbtn" onclick="closeModal()">${icon('x',17)}</button></div><div class="sheet-body">${body}</div>${footer?'<div class="sheet-foot row end">'+footer+'</div>':''}</section>`
 $('window').inert=true
 ;($('modal').querySelector('[autofocus]')||$('modal').querySelector('.sheet-foot .btn:not(:disabled)'))?.focus({preventScroll:true})
 if(!$('modal').contains(document.activeElement))$('modal').querySelector('button').focus({preventScroll:true})
}
function ask(title,html,yes,callback,danger=false){
 dialog(title,html,`<button class="btn" onclick="closeModal()">取消</button><button class="btn ${danger?'critical':'primary'}" id="confirm-ok">${esc(yes)}</button>`)
 $('confirm-ok').onclick=()=>{closeModal();callback()}
}
function dismissMenu(returnFocus=false){
 $('popup').hidden=true
 $('popup').innerHTML=''
 popFocus?.setAttribute('aria-expanded','false')
 if(returnFocus&&popFocus?.isConnected)popFocus.focus({preventScroll:true})
 popFocus=null
}
function menu(anchor,items){
 if(popFocus===anchor&&!$('popup').hidden){dismissMenu();return}
 dismissMenu()
 popFocus=anchor
 anchor.setAttribute('aria-expanded','true')
 const p=$('popup'),r=anchor.getBoundingClientRect()
 popActions=items
 p.hidden=false;p.setAttribute('role','menu')
 p.style.minWidth=Math.min(320,Math.max(r.width,164))+'px'
 p.innerHTML=items.map((x,i)=>x?`<button class="${x.danger?'danger':''}" ${x.disabled?'disabled':''} role="${'active' in x?'menuitemradio':'menuitem'}" ${'active' in x?'aria-checked="'+!!x.active+'"':''} onclick="runMenu(${i})">${x.icon?icon(x.icon):''}<span class="grow">${esc(x.label)}</span>${x.active?icon('check',15):''}</button>`:'<hr>').join('')
 const rightAlign=r.left>innerWidth/2
 p.style.left=Math.max(8,Math.min(innerWidth-p.offsetWidth-8,rightAlign?r.right-p.offsetWidth:r.left))+'px'
 const y=r.bottom+6+p.offsetHeight>innerHeight-8?r.top-6-p.offsetHeight:r.bottom+6
 p.style.top=Math.max(8,y)+'px'
 ;(p.querySelector('[aria-checked=true]')||p.querySelector('button:enabled'))?.focus({preventScroll:true})
}
function runMenu(i){const item=popActions[i];if(item&&!item.disabled){dismissMenu(true);item.action?.()}}
let fieldId=0
const fieldActions=new Map()
function field(label,value,options,onSelect){
 const id=fieldId++,name=options.find(([k])=>k===value)?.[1]??value
 fieldActions.set(id,anchor=>menu(anchor,options.map(([key,name])=>({label:name,active:key===value,action:()=>onSelect(key)}))))
 return `<button class="field" aria-haspopup="menu" aria-expanded="false" aria-label="${esc(label+'，'+name)}" onclick="fieldActions.get(${id})(this)"><span>${esc(name)}</span>${icon('chevron-down',15)}</button>`
}
document.addEventListener('pointerdown',e=>{if(!e.target.closest('#popup')&&!popFocus?.contains(e.target))dismissMenu()},true)
$('modal').addEventListener('click',e=>{if(e.target===$('modal'))closeModal()})
document.addEventListener('keydown',e=>{
 const pop=!$('popup').hidden
 if(pop){
   const items=[...$('popup').querySelectorAll('button:enabled')],n=items.indexOf(document.activeElement)
   if(['ArrowDown','ArrowUp','Home','End','Tab','Escape'].includes(e.key)){
     e.preventDefault();e.stopImmediatePropagation()
     if(e.key==='Escape'||e.key==='Tab'){dismissMenu(true);return}
     const i=e.key==='Home'?0:e.key==='End'?items.length-1:(n+(e.key==='ArrowDown'?1:-1)+items.length)%items.length
     items[i]?.focus()
   }
   return
 }
 if(!$('modal').hidden){
   if(e.key==='Escape'){e.preventDefault();e.stopImmediatePropagation();closeModal()}
   if(e.key==='Tab'){
     const arr=[...$('modal').querySelectorAll('button:enabled,input:enabled,textarea:enabled')].filter(el=>el.offsetParent)
     const target=e.shiftKey?arr.at(-1):arr[0]
     if(document.activeElement===(e.shiftKey?arr[0]:arr.at(-1))){e.preventDefault();target?.focus()}
   }
 }
},true)
window.addEventListener('resize',()=>dismissMenu())
const scrollTimers=new WeakMap()
document.addEventListener('scroll',e=>{
 const el=e.target
 if(!(el instanceof HTMLElement))return
 el.classList.add('scrolling')
 clearTimeout(scrollTimers.get(el))
 scrollTimers.set(el,setTimeout(()=>el.classList.remove('scrolling'),800))
},true)
document.addEventListener('scroll',e=>{if(!$('popup').hidden&&e.target!==$('popup'))dismissMenu()},true)
