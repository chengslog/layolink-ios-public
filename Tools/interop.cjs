// Used only by the macOS test job. A temporary key and the bundled example never enter the evidence.
const {webcrypto,randomBytes}=require('node:crypto')
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict')
async function verify(){
  const [mode,dir]=process.argv.slice(2)
  const example=JSON.parse(fs.readFileSync(path.join(__dirname,'..','Resources','Preview.json'),'utf8'))
  assert.equal(example.source,'preview-only')
  example.source='siyuan-export-v1'
  const file=name=>path.join(dir,name)
  if(mode==='send')fs.writeFileSync(file('key'),randomBytes(32).toString('hex'),{mode:0o600,flag:'wx'})
  const key=await webcrypto.subtle.importKey('raw',Buffer.from(fs.readFileSync(file('key'),'utf8'),'hex'),{name:'AES-GCM'},false,['encrypt','decrypt'])
  if(mode==='send'){
    const direction='chaoxi-desktop-v1',iv=randomBytes(12)
    const plain=Buffer.from(JSON.stringify({format:1,direction,profile:'example',transfer:'synthetic',snapshot:example}))
    const enc=await webcrypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:Buffer.from(direction)},key,plain)
    fs.writeFileSync(file('fixture.cx'),Buffer.concat([Buffer.from('CX1'),iv,Buffer.from(enc)]),{flag:'wx'})
    return
  }
  assert.equal(mode,'receive')
  const input=fs.readFileSync(file('reply.cx'))
  assert.equal(input.subarray(0,3).toString(),'CX1')
  const body=await webcrypto.subtle.decrypt({name:'AES-GCM',iv:input.subarray(3,15),additionalData:Buffer.from('chaoxi-phone-v1')},key,input.subarray(15))
  const reply=JSON.parse(Buffer.from(body).toString('utf8'))
  assert.equal(reply.transfer,'synthetic-phone')
  assert.equal(reply.direction,'chaoxi-phone-v1')
  assert.deepEqual(reply.baseline,reply.snapshot)
  for(const [domain,items] of [['things',['projects','areas','tags','tasks']],['journal',['stocks','entries','articles']]]){
    for(const k of items)assert.deepEqual(reply.snapshot[domain][k].map(e=>e.id),example[domain][k].map(e=>e.id))
  }
  console.log('PASS   Web Crypto / CryptoKit bidirectional transfer using fictional data')
}
verify().catch(error=>{console.error(error.message.slice(0,250));process.exitCode=1})
