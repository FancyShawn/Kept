// Offline prototype bundler. Run from the repository with node Design/Prototype/pack.mjs.
import fs from 'node:fs'
import path from 'node:path'
import {fileURLToPath} from 'node:url'
const dir=path.dirname(fileURLToPath(import.meta.url))
const file=name=>path.resolve(dir,name)
const read=name=>fs.readFileSync(file(name),'utf8')
const b64=(fileName,mime)=>'data:image/'+mime+';base64,'+fs.readFileSync(file(fileName)).toString('base64')
const lucide='../../build/kept-prototype/package/'
const list=fs.readdirSync(dir).filter(n=>n.endsWith('.js')&&n!=='icons.js')
const script=list.map(read).join('\n')
if(fs.existsSync(file(lucide+'icons'))){
  const icons={}
  for(const name of fs.readdirSync(file(lucide+'icons'))){
    const key=name.replace(/\.svg$/,'')
    if(!script.includes("'"+key+"'")&&!script.includes('"'+key+'"')&&!script.includes('`'+key+'`')) continue
    icons[key]=read(lucide+'icons/'+name).split(/<svg[^>]*>/)[1].split('</svg>')[0].trim().replace(/\s+/g,' ')
  }
  fs.writeFileSync(file('icons.js'),'/* Lucide v0.468.0\n'+read(lucide+'LICENSE')+'*/\nconst symbols = '+JSON.stringify(icons,null,1)+';\n')
  console.log('Symbols',Object.keys(icons).length)
}
const photos={}
for(const n of [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,22,24,28,29,30,31,32,33,34,35,36,37,90,92,93,94]){
  photos[n]=b64('../../Resources/Samples/'+n+'.jpg','jpeg')
}
const mark=b64('../../Brand/KeptMark.png','png')
const manifest={photos,logo:mark}
const html=read('index.html')
 .replace('../../Brand/KeptMark.png',mark)
 .replace(/<link rel="stylesheet" href="(.+?)">/g,(_,src)=>'<style>\n'+read(src)+'\n</style>')
 .replace(/<script src="(.+?)"><\/script>/g,(_,src)=>'<script>\n'+(src==='base.js'?'window.keptMedia='+JSON.stringify(manifest)+';\n':'')+read(src)+'\n</script>')
 .replace('</body>',()=>'\n<!-- Photos from the project sample library. Credits:\n'+read('../../Resources/Samples.txt').split('\n').filter(x=>x&&photos[x.split(' ')[0]]).join('\n').replaceAll('--','- -')+'\n-->\n</body>')
const out=file('../../build/在册-交互原型.html')
fs.mkdirSync(path.dirname(out),{recursive:true})
fs.writeFileSync(out,html)
console.log(out,fs.statSync(out).size)
