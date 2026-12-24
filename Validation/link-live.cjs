'use strict'
const fs=require('node:fs'),os=require('node:os'),path=require('node:path')
const assert=require('node:assert/strict')
const {spawn,execFileSync}=require('node:child_process')
const {once}=require('node:events')
const projects=process.env.LAYOLINK_PROJECTS||path.resolve(__dirname,'../..')
const inline=process.env.LAYOLINK_THINGS
const native=inline?null:require(path.join(projects,'siyuan-things/src/storage/nativeTransitions.ts'))
const journal=require(path.join(process.env.LAYOLINK_JOURNAL||path.join(projects,'投资手记'),'src/core.cjs'))
function desktopSource(){
 if(inline){
  const load=name=>new Function('require',fs.readFileSync(path.join(inline,'src/layolink',name+'.js'),'utf8').replace('export default ','return '))(require)
  return {createLink:load('protocol'),sdk:load('exchange')}
 }
 const bundled=fs.readFileSync(path.join(__dirname,'../Delivery/Desktop/Bridge/index.js'),'utf8')
 const bridge=new Function('module','require',bundled+'\nreturn {createLink,sdk,Plugin:module.exports}')({},name=>name==='siyuan'?{Plugin:class{}}:require(name))
 assert.equal(typeof bridge.Plugin.prototype.onload,'function')
 return bridge
}
const {createLink:create,sdk:embedded,Plugin}=desktopSource()
const root=fs.mkdtempSync(path.join(os.tmpdir(),'link-live-'))
const server=path.resolve(process.argv[2]),binary=path.resolve(process.argv[3])
const env={...process.env,DATA_DIR:path.join(root,'data'),GO_PROTOCOL_ADAPTER:'yes'}
fs.mkdirSync(env.DATA_DIR)
const command=(...args)=>execFileSync(server,args,{env,encoding:'utf8',timeout:20000}).trim()
const keys={}
for(const name of ['home','laptop','studio','phone','reader']){
 const file=command('register',name,['home','laptop','studio'].includes(name)?'writer':name==='reader'?'reader':'editor')
 keys[name]=fs.readFileSync(path.join(env.DATA_DIR,file),'utf8')
}
fs.writeFileSync(path.join(root,'phone'),keys.phone)
let port,child
const call=name=>async(method,body={})=>{
 const r=await fetch('http://127.0.0.1:'+port+'/v1/'+method,{method:'POST',headers:{Authorization:'Bearer '+keys[name],'Content-Type':'application/json'},body:JSON.stringify(body)})
 const data=await r.json()
 if(!r.ok)throw Object.assign(Error(data.error),{status:r.status,code:data.error})
 return data
}
const phone=action=>{
 execFileSync(binary,[root,action],{stdio:'inherit',timeout:45000})
 return JSON.parse(fs.readFileSync(path.join(root,'result')))
}
const clone=structuredClone
const task=(id,title)=>({id,title,order:1,status:'todo',created:1700000000000,updated:1700000000000,priority:'none',notes:'',tags:[]})
const initial={tasks:[{...task('daily','重复'),repeatRule:'daily',projectId:'p',headingId:'h',tags:['t']}],
 projects:[{id:'p',name:'项目',areaId:'a',order:1,headings:[{id:'h',title:'分组',order:1,privateExtension:'保留'}]}],
 areas:[{id:'a',name:'区域',order:1}],tags:[{id:'t',name:'标签',order:1}],trash:[],archive:[],
 stocks:[{id:'stock',name:'虚构',code:'000001',currency:'CNY',market:'SZ',status:'holding',createdAt:'2025-01-01T00:00:00Z'}],
 plans:[],entries:[],articles:[]}
function desktop(name){
 let db=clone(initial),writes=0,broken=false,connected=true,lose='',store={},guards=0,nextRead
 const beforeCall=async method=>{
  if(nextRead?.method===method&&--nextRead.n===0){const action=nextRead.fn;nextRead=null;await action()}
 }
 const names={'tasks-trash.json':'trash','tasks-archive.json':'archive'}
 const file=f=>names[f]||f.split('.')[0]
 const table={stock:'stocks',entry:'entries',plan:'plans',article:'articles'}
 const host={todos:{loadAll:async()=>{},storage:{binding:{docID:'things'},read:async f=>clone(db[file(f)]),
  writeFiles:async files=>{for(const [f,v] of Object.entries(files))db[file(f)]=clone(v);writes++}}},
 invest:{config:{},store:{read:async()=>clone({...db,link:{docID:'journal'},warnings:broken?['partial']:[]}),
  save:async(k,v,{expectedRevision})=>{
   if(k==='entry')journal.validateEntry(v)
   const rows=db[table[k]],old=rows.find(x=>x.id===v.id)
   assert.equal(old?._revision,expectedRevision)
   if(old)Object.assign(old,v);else rows.push(v)
   writes++
  },remove:async(k,v)=>{db[table[k]]=db[table[k]].filter(x=>x.id!==v.id);writes++}},
  savePreferences:async x=>Object.assign(host.invest.config,x)}}
 function restart(){
  const state=clone(store)
  return create(embedded).engine({state,profile:'demo',save:s=>{store=clone(s)},host:()=>host,call:async(method,b)=>{
   if(!connected)throw Error('offline')
   await beforeCall(method)
   if(method==='guard')guards++
   const result=await call(name)(method,b)
   if(lose===method){lose='';throw Error('lost')}
   return result
  }})
 }
 let engine=restart()
 return {get db(){return db},host,get writes(){return writes},get guards(){return guards},get state(){return store},restoreBackup:snapshot=>{db=clone(snapshot)},
  onCall(method,n,fn){nextRead={method,n,fn}},
  lose:m=>{lose=m},offline:b=>{connected=!b},broken:b=>{broken=b},restart:()=>{engine=restart()},run:a=>engine.run(a)}
}
async function boot(){
 process.env.LOCALAPPDATA=path.join(root,'private-pc')
 const events=new Map(),plugin=new Plugin()
 global.window={siyuan:{config:{system:{workspaceDir:'test-only'}}},addEventListener(){},removeEventListener(){}}
 const things={name:'siyuan-things',store:{}},invest={name:'siyuan-investment-journal',store:{}}
 Object.assign(plugin,{loadData:async()=>null,addTopBar(){},addCommand(){},eventBus:{on:(k,v)=>events.set(k,v),off:k=>events.delete(k)},app:{plugins:[things,invest]}})
 await plugin.onload()
 try{
  assert(plugin.auto&&!plugin.autoError)
  assert.equal(plugin.host().todos,things.store)
  events.get('sync-start')()
  things.syncInProgress=true;assert.throws(()=>plugin.host())
  assert(!fs.existsSync(process.env.LOCALAPPDATA))
 }finally{plugin.onunload()}
 assert.equal(events.size,0)
 console.log('PASS 打包入口模拟加载、未配对关闭、避开思源正在更新的窗口及卸载')
}
// Each first-pair case starts a separate, empty service with synthetic devices.
async function firstPair(mode){
 const pc=desktop('home'),remote=async()=>await call('phone')('init')
 const ids=list=>list.map(t=>t.id).sort()
 const empty=()=>{for(const kind of Object.keys(pc.db))pc.db[kind]=[]}
 const count=async n=>assert.equal((await remote()).rev,n)
 const joined=async(expected=['daily','mobile'])=>{
  await pc.run()
  const phoneBook=phone('pull'),now=await remote()
  assert.deepEqual(ids(now.view.packet.snapshot.things.tasks),expected)
  assert.deepEqual(ids(phoneBook.things.tasks),expected)
  assert.deepEqual(ids(pc.db.tasks),expected)
  assert.equal(now.rev,(await call('home')('writeback')).confirmed)
  pc.restart();await pc.run();phone('pull');await count(now.rev)
 }
 const initial=await remote()
 assert.equal(initial.view,null);await count(0)
 if(mode==='empty-pc'){
  empty();await pc.run();pc.restart();await pc.run()
  assert.equal(pc.state.view,null);assert.equal(pc.writes,0)
  phone('wait');phone('wait');await count(0)
  pc.db.tasks.push(task('daily','电脑先建'))
  await pc.run();await joined(['daily'])
 }else if(mode==='empty-phone'){
  empty();await pc.run()
  phone('wait');await count(0);phone('new');await count(1)
  await joined(['mobile'])
 }else if(mode==='phone-first'){
  phone('seed')
  const p=await remote()
  assert.equal(p.rev,1);assert.equal((await call('home')('writeback')).confirmed,0)
  assert.equal(p.view.packet.snapshot.things.tasks[0].reminder,undefined)
  assert.deepEqual(p.view.packet.snapshot.feeds,{market:{}})
  assert(!p.view.packet.baseline&&!p.view.packet.proposals&&!p.view.packet.studies)
  await joined()
  assert.equal(phone('pull').journal.stocks.length,1)
 }else if(mode==='full-library'||mode==='lost-order'||mode==='pc-library'){
  if(mode==='pc-library'){
   phone('wait')
   await pc.run()
  }
  const first=phone('rich'),snap=(await remote()).view.packet.snapshot
  const kinds=['tasks','areas','projects','tags','stocks','plans','entries','articles']
  for(const k of kinds){
   assert.equal((snap.things[k]||snap.journal[k]).length,1+(mode==='pc-library'&&pc.db[k].length?1:0))
   assert.deepEqual(ids(first.things[k]||first.journal[k]),ids(snap.things[k]||snap.journal[k]))
  }
  // Reopen the same SQLite volume with a fresh service process before the PC joins.
  const stopped=once(child,'exit');child.kill();await stopped
  await startService()
  assert.deepEqual((await remote()).view.packet.snapshot,snap)
  if(mode==='lost-order'){
   pc.onCall('push',2,()=>pc.lose('push'))
   await assert.rejects(pc.run(),/lost/)
   const orderOnly=pc.state.pending.body
   assert.deepEqual(orderOnly.changes,[])
   assert.deepEqual(orderOnly.orders.companyOrder.after,['mobileStock','stock'])
   assert(!orderOnly.afterPacket&&!pc.state.pending.sent)
   const incomplete=await call('home')('writeback')
   assert(incomplete.needsOrigin)
   assert.equal(incomplete.confirmed,0)
   assert.equal(pc.writes,0)
   pc.restart()
  }
  await joined()
  const merged=phone('pull'),stored=await remote()
  for(const k of kinds){
   const actual=merged.things[k]||merged.journal[k]
   assert.deepEqual(ids(actual),ids(pc.db[k]))
   assert.deepEqual(ids(actual),ids(stored.view.packet.snapshot.things[k]||stored.view.packet.snapshot.journal[k]))
  }
  const order=mode==='pc-library'?['stock','mobileStock']:['mobileStock','stock']
  assert.deepEqual(stored.view.packet.companyOrder,order)
  assert.deepEqual(pc.host.invest.config.companyOrder,order)
  assert.deepEqual(ids(merged.journal.stocks),['mobileStock','stock'])
  assert.deepEqual(ids(merged.journal.entries),['mobileEntry'])
  assert.equal(merged.journal.articles[0].body,'投资正文')
  assert.equal(merged.journal.plans[0].stockId,'mobileStock')
  assert.equal(pc.db.tasks.find(t=>t.id==='mobile').projectId,'mobileProject')
  assert.deepEqual(pc.db.tasks.find(t=>t.id==='mobile').tags,['mobileTag'])
 }else if(mode==='lost-phone'){
  phone('lostSeed');await count(1)
  await pc.run()
  phone('resend');await joined(['daily','later','mobile'])
 }else if(mode==='lost-pc'){
  pc.lose('push');await assert.rejects(pc.run(),/lost/)
  assert(pc.state.pending?.body?.seed);await count(1)
  pc.restart();await pc.run();await count(1)
  phone('first');await joined(['daily','phone'])
 }else if(mode==='race-pc'){
  pc.onCall('push',1,async()=>{phone('seed')})
  await pc.run();await joined()
  assert(!pc.state.rejected&&!pc.state.pending)
 }else if(mode==='race-phone'){
  const marker=path.join(root,'seed-ready')
  const proc=spawn(binary,[root,'race'],{stdio:'inherit',timeout:30000})
  const closed=once(proc,'exit')
  for(let i=0;i<400&&!fs.existsSync(marker)&&proc.exitCode===null;i++)await new Promise(r=>setTimeout(r,20))
  assert(fs.existsSync(marker),'phone did not checkpoint initial batch')
  try{await pc.run()}finally{fs.unlinkSync(marker)}
  assert.equal((await closed)[0],0)
  await joined()
 }else if(mode==='conflict'){
  phone('seed')
  pc.db.tasks.push(task('mobile','同一条的另一份内容'))
  await assert.rejects(pc.run(),/待核对/)
  const flagged=pc.state.review.issues
  assert.equal(flagged.length,1);assert.equal(flagged[0].id,'mobile')
  assert.equal(pc.writes,0);await count(1)
  assert.equal((await remote()).view.packet.snapshot.things.tasks[0].title,'手机先建')
  await pc.run('remote');await joined()
  assert.equal(pc.db.tasks.find(t=>t.id==='mobile').title,'手机先建')
 }else if(mode==='phone-conflict'){
  pc.db.tasks.push(task('mobile','来自电脑'))
  await pc.run()
  const accepted=phone('confirmFirst')
  assert.equal(accepted.things.tasks.find(t=>t.id==='mobile').title,'手机先建')
  await joined()
  assert.equal(pc.db.tasks.find(t=>t.id==='mobile').title,'手机先建')
 }else if(mode==='mixed-conflict'){
  phone('two')
  pc.db.tasks.push(task('mobile','电脑版本一'),task('mobile2','电脑版本二'))
  await assert.rejects(pc.run(),/待核对/)
  const issues=pc.state.review.issues
  assert.deepEqual(ids(issues),['mobile','mobile2'])
  await assert.rejects(pc.run(['local','']),/逐项选择/)
  await assert.rejects(pc.run(['remote']),/逐项选择/)
  assert.equal(pc.writes,0);await count(1)
  await pc.run(issues.map(i=>i.id==='mobile'?'local':'remote'))
  await joined(['daily','mobile','mobile2'])
  for(const rows of [pc.db.tasks,phone('pull').things.tasks,(await remote()).view.packet.snapshot.things.tasks]){
   assert.equal(rows.find(t=>t.id==='mobile').title,'电脑版本一')
   assert.equal(rows.find(t=>t.id==='mobile2').title,'第二条手机资料')
  }
  assert.equal(pc.state.recovery.issues.length,2)
 }else if(mode==='tags'){
  phone('tagOnly')
  assert.equal((await remote()).view.packet.snapshot.things.tags[0].id,'mobileTag')
  await joined(['daily'])
  assert.deepEqual(ids(phone('pull').things.tags),['mobileTag','t'])
 }else throw Error('unknown fixture')
 console.log('PASS fresh NAS',mode)
}
async function startService(){
 child=spawn(server,[],{env,stdio:['ignore','pipe','inherit']})
 port=(await once(child.stdout,'data'))[0].toString().trim().split(' ')[1]
 fs.writeFileSync(path.join(root,'port'),port)
}
async function mobile(){
 const a=desktop('home'),b=desktop('laptop')
 await a.run();await b.run();phone('first');await a.run();await b.run()
 const find=(pc,id)=>pc.db.tasks.find(t=>t.id===id)
 assert.equal(find(a,'phone').title,'手机原有')
 assert.equal(find(b,'phone').title,'手机原有')
 phone('offline');phone('retry');await b.run();await a.run()
 assert.equal(find(b,'phone').title,'offline')
 find(a,'phone').title='remote'
 await a.run()
 assert.equal(phone('conflict').things.tasks.find(t=>t.id==='phone').title,'remote')
 phone('lose');phone('retry');await a.run();await b.run()
 assert.equal(find(b,'later').title,'发送中编辑')
 assert.equal(b.db.entries.length,1)
 const legacy=process.argv[5]==='legacy'
 find(a,'phone').title='电脑标题'
 await a.run()
 const field=phone('fields').things.tasks.find(t=>t.id==='phone')
 assert.equal(field.notes,'来自手机')
 assert.equal(field.title,'电脑标题')
 await b.run();await a.run()
 assert.equal(find(b,'phone').notes,'来自手机')
 find(a,'phone').title='唤醒'
 await a.run()
 const current=phone(legacy?'legacy':'watch')
 assert.equal(current.things.tasks.find(t=>t.id==='phone').title,'唤醒')
 phone('undo')
 await b.run()
 assert.equal(find(b,'phone').title,'唤醒')
 if(legacy){console.log('PASS legacy 403 + incremental catchup + fields + undo');return}
 phone('receipt')
 const waiting=spawn(binary,[root,'wake'],{stdio:'inherit',timeout:30000})
 const finished=once(waiting,'exit')
 for(let i=0;i<200&&!fs.existsSync(path.join(root,'watching'));i++)await new Promise(done=>setTimeout(done,25))
 assert(fs.existsSync(path.join(root,'watching')))
 await new Promise(done=>setTimeout(done,300))
 find(a,'phone').title='notify'
 await a.run()
 assert.equal((await finished)[0],0)
 assert.equal(JSON.parse(fs.readFileSync(path.join(root,'result'))).things.tasks.find(t=>t.id==='phone').title,'notify')
 const phoneReceipt=async()=>{const device=await call('phone')('init');return (await call('phone')('receipts',{epoch:device.epoch})).devices.find(d=>d.id==='phone').verified}
 const before=await phoneReceipt()
 find(a,'phone').title='disk'
 await a.run()
 phone('readback')
 assert.equal(await phoneReceipt(),before)
 phone('receipt')
 assert((await phoneReceipt())>before)
 console.log('PASS live watch wake, corrupt readback suppressed receipt, repair and retry')
 find(a,'phone').title='PC-phone'
 find(a,'daily').title='PC-daily'
 a.db.tasks.push(task('fromPC','来自电脑'))
 await a.run()
 phone('partial')
 await b.run()
 assert.equal(find(b,'free').title,'不相关')
 assert.equal(find(b,'phone').title,'PC-phone')
 const one=phone('one')
 assert.equal(one.things.tasks.find(t=>t.id==='daily').title,'PC-daily')
 phone('second');await b.run()
 assert.equal(find(b,'phone').title,'本机-phone')
 assert.equal(phone('review').journal.entries.length,1)
 assert.equal(phone('multiple').journal.entries.length,2)
 assert.equal(phone('pull').journal.entries.length,2)
 console.log('PASS Windows A + B, mobile push/pull, offline restart, conflict, lost response + subsequent edit')
}
async function main(){
 if(!inline)await boot()
 await startService()
 if(inline&&process.argv[4]==='mobile')return mobile()
 if(process.argv[4])return firstPair(process.argv[4])
 const home=desktop('home'),pc=desktop('laptop')
 assert.equal((await call('home')('init')).rev,0)
 const remote=async()=> (await call('home')('init')).view.packet.snapshot
 await home.run();await pc.run()
 assert.equal((await remote()).things.tasks.length,1)
 let book=phone('first')
 assert.equal(book.things.tasks.length,2)
 assert.equal(book.things.projects[0].headings[0].id,'h')
 const both=await Promise.allSettled([home.run(),pc.run()])
 assert(both.some(x=>x.status==='fulfilled'))
 assert.equal(home.guards+pc.guards,1)
 for(const client of [home,pc]){
  await client.run()
  assert.equal(client.writes,1)
  assert.equal(client.db.tasks.filter(x=>x.id==='phone').length,1)
  assert.equal(client.state.verified,(await call('home')('writeback')).confirmed)
  await client.run();assert.equal(client.writes,1)
 }
 console.log('PASS 独立双桌面争用同一批，单次公共确认，两端各写入一次且无外部文件同步')
 home.offline(true)
 pc.db.projects[0].headings[0].title='笔记本分组'
 pc.db.tags[0].name='平铺标签'
 pc.db.plans.push({id:'plan',stockId:'stock',buyReason:'虚构逻辑'})
 pc.db.articles.push({id:'article',stockId:'stock',title:'虚构文章',createdAt:'2026-01-01T00:00:00Z',body:'虚构正文'})
 pc.db.tasks.push(task('pc','笔记本'))
 await pc.run()
 book=phone('pull')
 home.offline(false)
 const nativeBefore=home.writes
 await home.run()
 assert.equal(home.writes,nativeBefore+3)
 assert(home.db.tasks.some(x=>x.id==='pc'))
 assert.equal(home.db.articles[0].body,'虚构正文')
 assert.equal(home.db.plans[0].buyReason,'虚构逻辑')
 assert.equal(home.db.tags[0].name,'平铺标签')
 assert(book.things.tasks.some(x=>x.id==='pc'))
 assert.equal(home.db.projects[0].headings[0].privateExtension,'保留')
 assert.equal(book.things.projects[0].headings[0].title,'笔记本分组')
 assert(!book.things.projects[0].headings[0].privateExtension)
 assert.equal(book.things.tags[0].name,'平铺标签')
 assert.equal(book.journal.articles[0].body,'虚构正文')
 assert.equal(book.journal.plans[0].buyReason,'虚构逻辑')
 console.log('PASS 分组、标签、计划、文章及插件私有扩展保留')
 home.offline(true)
 book=phone('complete');await pc.run()
 assert(pc.db.tasks.some(x=>x.recurrenceSourceId==='daily'))
 const dormant=home.writes
 home.offline(false)
 await home.run()
 assert.equal(home.writes,dormant+1)
 pc.offline(true)
 console.log('PASS 家里电脑离线，笔记本单独接收手机完成并写入原插件')
 const first=home.db.tasks.find(x=>x.recurrenceSourceId==='daily')
 assert(first&&!first.recurrenceGeneratedAt&&home.db.tasks.find(x=>x.id==='daily').recurrenceGeneratedAt)
 const snapshot={tasks:home.db.tasks,archived:[],trash:[]}
 const observation=native.seedTaskObservation(snapshot,'demo')
 const legacy=clone(snapshot)
 const wrong=legacy.tasks.find(x=>x.id===first.id)
 wrong.recurrenceGeneratedAt=wrong.created
 const oldObs=native.seedTaskObservation(legacy,'demo')
 wrong.status='done'
 assert.equal((await native.planTaskTransitions(legacy,oldObs)).snapshot.tasks.length,legacy.tasks.length)
 first.status='done'
 const planned=await native.planTaskTransitions(snapshot,observation)
 home.db.tasks=planned.snapshot.tasks
 const third=home.db.tasks.find(x=>x.recurrenceSourceId===first.id)
 assert(third)
 await home.run();phone('pull')
 book=phone('complete');await home.run()
 assert.equal(book.things.tasks.filter(x=>x.recurrenceSourceId).length,3)
 assert.equal(home.db.tasks.filter(x=>x.recurrenceSourceId===third.id).length,1)
 console.log('PASS 手机→桌面→手机连续完成，三次后继无重复')
 phone('lose');book=phone('retry')
 assert(book.things.tasks.some(x=>x.id==='later'))
 home.lose('confirm');await assert.rejects(home.run(),/lost/);const count=home.writes
 home.restart();await home.run();assert.equal(home.writes,count)
 assert.equal(home.db.entries.length,1)
 home.db.articles=[]
 await assert.rejects(home.run(),/核对/)
 assert.equal((await remote()).journal.articles.length,1)
 await home.run('local')
 assert.equal((await remote()).journal.articles.length,0)
 home.db.entries[0].title='电脑修改'
 home.lose('push');await assert.rejects(home.run(),/lost/);home.restart();await home.run()
 book=phone('delete');await home.run()
 assert.equal(book.journal.entries[0].title,'电脑修改')
 assert.equal(home.db.trash.length,1)
 assert(!home.db.tasks.some(x=>x.id==='later'))
 const removed=home.db.tasks.splice(home.db.tasks.findIndex(x=>x.id==='pc'),1)
 home.db.trash.push({id:'removed',tasks:removed})
 await home.run();assert(!phone('pull').things.tasks.some(x=>x.id==='pc'))
 console.log('PASS 丢响应重启、确认重放、发送中编辑、交易一次、双向删除')
 phone('offline');phone('retry');await home.run()
 assert.equal(home.db.tasks.find(x=>x.id==='phone').title,'offline')
 home.offline(true);home.db.tasks.push(task('offline','断网'))
 await assert.rejects(home.run(),/offline/);assert(home.state.offline)
 home.restart();home.offline(false);await home.run()
 for(let i=0;i<23;i++){home.db.tasks.find(x=>x.id==='offline').title='r'+i;await home.run()}
 assert.equal(phone('pages').things.tasks.find(x=>x.id==='offline').title,'r22')
 home.db.tasks.find(x=>x.id==='phone').title='remote'
 await home.run()
 assert.equal(phone('conflict').things.tasks.find(x=>x.id==='phone').title,'remote')
 console.log('PASS 离线重连、分页、手机冲突核对')
 pc.offline(false);await pc.run()
 assert.equal(pc.db.entries.length,1)
 assert.equal(home.db.entries.length,1)
 console.log('PASS 笔记本离线时家里电脑独立收发，轮换后交易唯一')
 const old=clone(pc.db)
 home.db.tasks.find(t=>t.id==='phone').title='new'
 await home.run();await pc.run()
 pc.restoreBackup(old);await assert.rejects(pc.run(),/核对/)
 await pc.run('remote')
 assert.equal(pc.db.tasks.find(t=>t.id==='phone').title,'new')
 assert.equal((await remote()).things.tasks.find(t=>t.id==='phone').title,'new')
 home.broken(true);await assert.rejects(home.run(),/读取/);home.broken(false)
 home.host.todos.hasPendingWrites=true;await assert.rejects(home.run());home.host.todos.hasPendingWrites=false
 const plugin=home.host.invest;delete home.host.invest;await assert.rejects(home.run());home.host.invest=plugin
 const empty=clone(home.db)
 for(const k of ['tasks','projects','tags','areas','stocks','entries','plans','articles'])home.db[k]=[]
 await assert.rejects(home.run(),/为空/);home.restoreBackup(empty)
 const before=home.writes
 await Promise.all([home.run(),home.run(),home.run()]);assert.equal(home.writes,before)
 await assert.rejects(call('reader')('push',{}),e=>e.status===403)
 // A new device starts with empty but initialized plugin stores. Import only committed rows.
 const studio=desktop('studio')
 for(const k of Object.keys(studio.db))studio.db[k]=[]
 const checkpoint=await call('home')('writeback'),serverBefore=await remote()
 await studio.run()
 assert.equal(studio.state.verified,checkpoint.confirmed)
 assert.equal((await call('home')('writeback')).rev,checkpoint.rev)
 assert.deepEqual(await remote(),serverBefore)
 assert.equal(studio.db.tasks.length,serverBefore.things.tasks.length)
 assert.equal(studio.db.entries.length,serverBefore.journal.entries.length)
 assert.equal(studio.db.projects.length,serverBefore.things.projects.length)
 const current=studio.writes
 studio.restart();await studio.run()
 assert.equal(studio.writes,current)
 console.log('PASS 新电脑空库从 NAS 接入，不清除其他设备，不增加服务端批次，重启不重复')
 // A lost reservation never touched SiYuan. Let the real server's deadline pass.
 await pc.run()
 phone('complete')
 const idleWrites=pc.writes
 pc.lose('reserve');await assert.rejects(pc.run(),/lost/)
 pc.offline(true)
 await assert.rejects(home.run(),/正在写回/)
 assert.equal(home.writes,before)
 await new Promise(resolve=>setTimeout(resolve,31000))
 await home.run()
 assert.equal(home.writes,before+1)
 pc.offline(false);pc.restart();await pc.run()
 assert.equal(pc.writes,idleWrites+1)
 await pc.run();assert.equal(pc.writes,idleWrites+1)
 console.log('PASS 预约响应丢失后真实等待 31 秒，另一台独立接手，原持有者重启无重写')
 // Drop the response after the server granted the claim. An inspect response cannot authorize re-application.
 await pc.run()
 const finalPhone=phone('complete')
 home.lose('begin');await assert.rejects(home.run(),/lost/);home.restart()
 await assert.rejects(home.run(),/未确认写回/)
 assert.equal(home.writes,before+1)
 home.db.tasks=clone(finalPhone.things.tasks);await home.run()
 assert(!home.state.claim)
 console.log('PASS 空库不清除，领取响应丢失不重写，核对一致后确认')
 await pc.run()
 // Interrupt authorization before the write, then reconcile from the peer after explicit recovery.
 const another=phone('complete')
 pc.lose('guard');await assert.rejects(pc.run(),/lost/)
 const req=pc.state.claim.request
 command('freeze',String(req.rev),req.request)
 await assert.rejects(home.run(),/冻结/)
 await assert.rejects(home.run({recover:req.request}),e=>e.code==='readback_mismatch')
 home.db.tasks=clone(another.things.tasks)
 await home.run({recover:req.request})
 pc.restart();await pc.run()
 assert(!pc.state.claim)
 console.log('PASS 写前授权失联不继续，冻结回读不符拒绝，另一台一致后核销')
 // Mixed origin: the phone completes a task while a native trade is already durable on the laptop.
 const priorCount=home.writes
 phone('complete')
 pc.db.entries.push({...pc.db.entries[0],id:'native-trade',title:'电脑原生新交易'})
 pc.lose('push');await assert.rejects(pc.run(),/lost/)
 assert((await call('home')('writeback')).needsOrigin)
 await assert.rejects(home.run(),/提交修改的电脑/)
 assert.equal(home.writes,priorCount)
 pc.restart();await pc.run()
 await home.run()
 assert.equal(home.writes,priorCount+2)
 assert.equal(home.db.entries.filter(e=>e.id==='native-trade').length,1)
 pc.restart();await pc.run()
 assert.equal(phone('pull').journal.entries.filter(e=>e.id==='native-trade').length,1)
 assert.equal((await call('home')('writeback')).needsOrigin,false)
 const revBefore=(await call('home')('init')).rev
 assert.equal((await call('laptop')('confirm',{...req,afterPacket:pc.state.anchor})).state,'done')
 assert.equal((await call('home')('writeback')).confirmed,revBefore)
 console.log('PASS 手机与电脑并发、原生交易只记一次、迟到旧回执不回退')
 await studio.run()
 const changes=studio.writes
 home.db.tasks.push(task('copy-test','网络异常'))
 home.db.entries.push({...home.db.entries[0],id:'copy-trade',title:'只写一遍'})
 await home.run()
 // Lose network after the first local write, before writing the investment plugin.
 studio.onCall('writeback',4,()=>{throw Error('interrupt copy')})
 await assert.rejects(studio.run(),/interrupt copy/)
 assert.equal(studio.writes,changes+1)
 assert(studio.state.replica)
 assert(!studio.db.entries.some(e=>e.id==='copy-trade'))
 studio.restart();await studio.run()
 assert(!studio.state.replica)
 assert.equal(studio.writes,changes+2)
 assert.equal(studio.db.entries.filter(e=>e.id==='copy-trade').length,1)
 assert.equal(studio.db.tasks.filter(e=>e.id==='copy-test').length,1)
 // Concurrent independent PC edits should merge. A real overlap must pause instead.
 studio.db.tasks.push(task('studio-local','独立新增'))
 home.db.tasks.push(task('home-local','家庭新增'))
 await home.run();await studio.run();await home.run()
 assert(home.db.tasks.some(e=>e.id==='studio-local'))
 assert(studio.db.tasks.some(e=>e.id==='home-local'))
 const modify=(d,t)=>{d.db.tasks.find(e=>e.id==='copy-test').title=t}
 modify(home,'家庭修改');modify(studio,'工作室修改')
 await home.run()
 await assert.rejects(studio.run(),/核对/)
 assert.equal(studio.db.tasks.find(e=>e.id==='copy-test').title,'工作室修改')
 await studio.run('remote')
 assert.equal(studio.db.tasks.find(e=>e.id==='copy-test').title,'家庭修改')
 // Catch a user edit between checking the server and writing the local task list.
 modify(home,'来自 NAS');await home.run()
 studio.onCall('writeback',3,()=>modify(studio,'刚刚键入'))
 await assert.rejects(studio.run(),/写入前已变化/)
 assert.equal(studio.db.tasks.find(e=>e.id==='copy-test').title,'刚刚键入')
 studio.restart();await assert.rejects(studio.run(),/核对/)
 await studio.run('local');await home.run()
 assert.equal(home.db.tasks.find(e=>e.id==='copy-test').title,'刚刚键入')
 // Stop before touching either plugin if a newer revision arrives during authorization.
 home.db.tasks.push(task('newer','同时变动'))
 await home.run()
 const beforeMoving=studio.writes
 studio.onCall('writeback',3,async()=>{
  home.db.tasks.find(e=>e.id==='newer').title='更新一批'
  await home.run()
 })
 await assert.rejects(studio.run(),/新批次/)
 assert.equal(studio.writes,beforeMoving)
 studio.restart();await studio.run()
 assert.equal(studio.db.tasks.find(e=>e.id==='newer').title,'更新一批')
 assert.equal(studio.writes,beforeMoving+1)
 await pc.run()
 assert.equal(pc.db.entries.filter(e=>e.id==='copy-trade').length,1)
 assert.equal(phone('pull').journal.entries.filter(e=>e.id==='copy-trade').length,1)
 console.log('PASS 跨插件中断恢复、并行新增合并、冲突保留两端、写入时本机或 NAS 变化均中止，三台电脑与手机收敛')
 command('revoke','phone');phone('revoked')
 command('revoke','laptop');await assert.rejects(pc.run(),e=>e.status===401)
 console.log('PASS 旧快照保护、插件读取异常、缺失、单飞、权限撤销')
}
main().catch(e=>{console.error(e);process.exitCode=1}).finally(async()=>{
 if(child&&child.exitCode===null){child.kill();await once(child,'exit')}
 fs.rmSync(root,{recursive:true,force:true})
})
