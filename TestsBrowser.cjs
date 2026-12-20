const {readFileSync}=require('node:fs')
const vm=require('node:vm')
const assert=require('node:assert/strict')
const {randomUUID}=require('node:crypto')
const test=require('node:test')

function player(hostname){
 let click,message,response
 const video={clientWidth:400,clientHeight:300,readyState:4,paused:false,
  pause(){this.paused=true},currentSrc:'movie',getClientRects:()=>[{}],
  getBoundingClientRect:()=>({left:0,right:400,top:0,bottom:300}),
  duration:120,currentTime:40,seekable:{length:1,start:()=>0,end:()=>120},
  addEventListener(_,cb){cb()}}
 const document={addEventListener(_,cb){click=cb},hasFocus:()=>true,activeElement:{closest:()=>null},
  querySelectorAll:()=>[video],querySelector:()=>null}
 const location={hostname,protocol:'https:',pathname:hostname.includes('youtube')?'/watch':'/watch/1',href:'first'}
 const window={}
 vm.runInNewContext(readFileSync('Safari/video.js','utf8'),{document,window,top:window,location,
  crypto:{randomUUID},setTimeout:()=>{},safari:{self:{addEventListener(_,cb){message=cb}},
    extension:{dispatchMessage(_,{value}){response=value}}}})
 const select=()=>click({isTrusted:true,clientX:10,clientY:10})
 async function run(expected='',delta=0,precise=true){
   response=undefined
   await message({name:'control',message:{expected,delta,precise,until:Date.now()+500}})
   return response
 }
 return {video,document,location,select,run}
}
test('YouTube selection, paused step and focus loss',async()=>{
 const {video,document,location,select,run}=player('www.youtube.com')
 assert.equal(await run(),'')
 select()
 const id=(await run()).split('|')[1]
 assert.equal(video.paused,false)
 assert.equal(await run(id,1),'YouTube|'+id+'|period')
 assert.equal(video.paused,true)
 assert.equal(await run(id,-1),'YouTube|'+id+'|comma')
 document.activeElement.isContentEditable=true
 assert.equal(await run(id,-1),'')
 document.activeElement.isContentEditable=false
 location.href='second'
 assert.equal(await run(id,1),'')
})
test('Netflix seek range and fallback',async()=>{
 const {video,select,run}=player('www.netflix.com')
 select()
 const id=(await run()).split('|')[1]
 assert.equal(video.currentTime,40)
 assert.equal(await run(id,1),'Netflix|'+id+'|')
 assert.equal(video.currentTime,41)
 video.currentTime=120
 assert.equal(await run(id,1),'coarse')
 assert.equal(video.currentTime,120)
 assert.equal(await run(id,-1,false),'Netflix|'+id+'|left')
})
test('A different focused control, an ad and a live stream block input',async()=>{
 const {document,video,select,run}=player('www.youtube.com')
 select()
 const id=(await run()).split('|')[1]
 document.activeElement={closest:()=>null}
 assert.equal(await run(id,1),'')
 select()
 document.querySelector=()=>({})
 assert.equal(await run(id,1),'')
 document.querySelector=()=>null
 video.duration=Infinity
 assert.equal(await run(id,1),'')
 assert.equal(video.paused,false)
})
test('YouTube ten-second action requests one shortcut and no additional DOM seek',async()=>{
 const {video,select,run}=player('www.youtube.com')
 select()
 const id=(await run()).split('|')[1]
 assert.equal(await run(id,1,false),'YouTube|'+id+'|l')
 assert.equal(await run(id,-1,false),'YouTube|'+id+'|j')
 assert.equal(video.currentTime,40)
 assert.equal(video.paused,false)
})
test('Automatic checks discover the selected player without playback or seeking',async()=>{
 for(const host of ['www.youtube.com','www.netflix.com']){
   const {video,select,run}=player(host)
   assert.equal(await run(),'')
   select()
   const response=await run()
   assert.ok(response.endsWith('|'))
   assert.equal(await run(),response)
   assert.equal(video.paused,false)
   assert.equal(video.currentTime,40)
 }
})
