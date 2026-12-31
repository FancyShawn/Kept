"use strict";
const fs = require("node:fs");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const html = fs.readFileSync("Resources/AnnualInventory.html","utf8");
const script = html.match(/<script>([\s\S]+)<\/script>/)[1];
assert.match(html,/connect-src 'none'/);
const inputs = {
  folder:{addEventListener(type,handler){this.change=handler}},
  year:{value:"",addEventListener(type,handler){this.input=handler}},
  save:{},status:{}
};
const context = {document:{getElementById:key=>inputs[key]},URL,Blob};
vm.runInNewContext(script,context);
const selected = ["2025/旅行/a.HEIC","2025/旅行/a.MOV","2025/旅行/a.XMP","2025/readme.txt","2025/.hidden/foo.JPG","2025/Photos.photoslibrary/p.jpg"];
const file = path => ({name:path.split("/").at(-1),webkitRelativePath:path,size:64});
inputs.folder.files = selected.map(file);
inputs.folder.change();
assert.equal(inputs.save.hidden,false);
assert.match(inputs.status.textContent,/192 字节/);
const output = context.buildAnnualList(inputs.folder.files);
assert.equal(output.format,"kept-annual-1");
assert.equal(output.year,2025);
assert.deepEqual(Array.from(output.files,row=>row.Path),["旅行/a.HEIC","旅行/a.MOV","旅行/a.XMP"]);
assert.throws(()=>context.buildAnnualList([file("2025/a.jpg"),file("2024/b.jpg")]));
assert.equal(context.buildAnnualList([file("旧相册/杭州/a.jpg")],"2022").year,2022);
assert.throws(()=>context.buildAnnualList([file("2025/a.jpg")],"2022"));
assert.throws(()=>context.buildAnnualList([file("甲/a.jpg"),file("乙/b.jpg")],"2022"));
inputs.folder.files = [{...file("2025/旅行/视频.mov"),size:1_450_000_000}];
inputs.folder.change();
assert.match(inputs.status.textContent,/1\.45 GB/);
assert.equal(inputs.status.title,"1450000000 字节");
assert.equal(inputs.save.download,"在册-目标清单-2025.json");
assert.equal(inputs.save.hidden,false);
inputs.year.value = "2024";
inputs.year.input();
assert.equal(inputs.save.hidden,true);
assert.equal(inputs.folder.value,"");
inputs.year.value = "";
inputs.folder.files = [file("照片/未分类.jpg")];
inputs.folder.change();
assert.equal(inputs.save.hidden,true);
console.log("PASS · offline folder picker, path root, sidecars, hidden and mixed-year exclusion");
