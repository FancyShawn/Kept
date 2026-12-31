'use strict';
function preview(id){
 if(id==null){toast('没有可预览的素材');return}
 let ids=isGallery()?displaySet().arr.map(a=>a.id):active().map(a=>a.id)
 if(!ids.includes(id))ids=[id]
 previewFocus=document.activeElement
 V={ids,index:ids.indexOf(id),scale:1,x:0,y:0,show:innerWidth>=1000}
 $('shell').inert=true
 $('viewer').hidden=false
 setViewer(V.index)
 $('viewer').querySelector('.v-back').focus({preventScroll:true})
}
function exitPreview(restore=true){
 if(!V)return
 const id=V.ids[V.index]
 V=null;$('viewer').hidden=true;$('viewer').innerHTML='';$('shell').inert=false
 if(!restore)return
 if(isGallery()&&displaySet().arr.some(a=>a.id===id)){
   chooseFirst(asset(id));draw()
   const tile=document.querySelector('[data-tile="'+id+'"] .photo-hit')
   tile?.focus({preventScroll:true});tile?.scrollIntoView({block:'nearest'})
 }else if(previewFocus?.isConnected)previewFocus.focus({preventScroll:true})
}
function viewerInfo(){V.show=!V.show;renderViewer()}
function viewerZoom(z){
 V.scale=Math.min(4,Math.max(1,z))
 if(V.scale===1)V.x=V.y=0
 syncTransform()
}
function setViewer(index){
 if(index<0||index>=V.ids.length)return
 V.index=index;V.scale=1;V.x=0;V.y=0
 const a=asset(V.ids[index])
 V.open=evidence(a).find(l=>l.missing||l.pending)?.key||''
 renderViewer()
}
function syncTransform(){
 const image=$('v-source'),box=$('v-mat')
 if(!image||!V)return
 const bound=(v,max)=>Math.max(-Math.max(0,max),Math.min(Math.max(0,max),v))
 V.x=bound(V.x,(image.offsetWidth*V.scale-box.clientWidth)/2)
 V.y=bound(V.y,(image.offsetHeight*V.scale-box.clientHeight)/2)
 image.style.transform=`translate(${V.x}px,${V.y}px) scale(${V.scale})`
 box.classList.toggle('zoomed',V.scale>1)
 $('v-scale').textContent=V.scale===1?'适应':Number(V.scale.toFixed(1))+'×'
 $('v-minus').disabled=V.scale===1;$('v-plus').disabled=V.scale===4
}
function renderViewer(){
 if(!V)return
 const {index,ids,show}=V,id=ids[index],a=asset(id),fav=S.favs.has(id)
 const start=Math.max(0,Math.min(index-3,ids.length-7)),tiles=ids.slice(start,start+7)
 $('viewer').innerHTML=`<div class="v-wrap">
 <div class="row v-tools"><button class="iconbtn v-back" title="返回 (Esc)" aria-label="退出预览" onclick="exitPreview()">${icon('chevron-left',20)}</button>
 <div class="row v-zoom"><button class="iconbtn" id="v-minus" onclick="viewerZoom(V.scale-.5)" aria-label="缩小">${icon('minus',16)}</button><button id="v-scale" title="适应窗口 (0)" onclick="viewerZoom(1)">适应</button><button class="iconbtn" id="v-plus" onclick="viewerZoom(V.scale+.5)" aria-label="放大">${icon('plus',16)}</button></div>
 <div class="grow v-center"><b class="elide">${esc(a.place)}</b><div class="sub elide">${fullDate(a.date)}　·　${index+1} / ${ids.length}</div></div>
 <div class="row v-actions">${show?'':`<button class="iconbtn ${fav?'loved':''}" aria-label="收藏" onclick="star(${id})">${icon('heart',17)}</button><button class="iconbtn" aria-label="移入回收站" onclick="trashPrompt([${id}])">${icon('trash-2',16)}</button>`}
 <button class="iconbtn" aria-pressed="${show}" title="切换详情 (I)" aria-label="切换详情" onclick="viewerInfo()">${icon('panel-right',17)}</button></div></div>
 <div class="v-mat" id="v-mat"><img id="v-source" alt="${a.name}" src="${img(id)}"></div>
 <div class="v-strip row">
 <button class="iconbtn" aria-label="上一张" onclick="setViewer(V.index-1)" ${index===0?'disabled':''}>${icon('chevron-left',18)}</button>
 <div class="v-film">${tiles.map((n,i)=>`<button title="${asset(n).name}" aria-label="预览 ${asset(n).name}" aria-pressed="${id===n}" onclick="setViewer(${i+start})"><img src="${img(n)}" alt=""></button>`).join('')}</div>
 <button class="iconbtn" aria-label="下一张" onclick="setViewer(V.index+1)" ${index===ids.length-1?'disabled':''}>${icon('chevron-right',18)}</button></div>
 <div class="sub v-caption">${a.name}　·　${a.kind==='视频'?'视频封面':a.kind==='实况'?'实况静帧':'示例预览'}　·　${a.size}</div>
 </div>${show?inspector(a,true):''}`
 const box=$('v-mat')
 $('v-source').onload=syncTransform
 box.ondblclick=()=>viewerZoom(V.scale===1?2:1)
 box.onwheel=e=>{e.preventDefault();viewerZoom(Math.round(V.scale*(e.deltaY<0?1.2:.84)*10)/10)}
 box.onpointerdown=e=>{
   if(V.scale<=1)return
   box.setPointerCapture(e.pointerId)
   const ox=e.clientX-V.x,oy=e.clientY-V.y
   box.onpointermove=ev=>{if(!V)return;V.x=ev.clientX-ox;V.y=ev.clientY-oy;syncTransform()}
   box.onlostpointercapture=()=>box.onpointermove=null
 }
 syncTransform()
}
function previewKey(e){
 const actions={escape:exitPreview,' ':exitPreview,'0':()=>viewerZoom(1),'+':()=>viewerZoom(V.scale+.5),'=':()=>viewerZoom(V.scale+.5),'-':()=>viewerZoom(V.scale-.5),arrowleft:()=>setViewer(V.index-1),arrowright:()=>setViewer(V.index+1),i:viewerInfo,f:()=>star(V.ids[V.index])}
 const action=actions[e.key.toLowerCase()]
 if(action){e.preventDefault();action()}
}
