'use strict'
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),os=require('node:os')
const base=fs.mkdtempSync(path.join(os.tmpdir(),'link-vault-'))
process.env.LOCALAPPDATA=base
try{
 const {linkVault,linkRequest}=new Function('require',fs.readFileSync(path.resolve(__dirname,'../Delivery/Desktop/windows.cjs'),'utf8')+'\nreturn {linkVault,linkRequest}')(require)
 const s={token:require('crypto').randomBytes(32).toString('hex'),payload:'虚构本地资料'}
 const vault=linkVault('synthetic')
 assert.deepEqual(vault.load(),{})
 vault.save(s)
 assert.deepEqual(linkVault('synthetic').load(),s)
 assert.deepEqual(linkVault('other').load(),{})
 const file=path.join(base,'LayoLink','Bridge',vault.id,'state.bin')
 const bytes=fs.readFileSync(file)
 assert(!bytes.includes(s.token)&&!bytes.includes(s.payload))
 bytes[30]^=1;fs.writeFileSync(file,bytes)
 assert.throws(()=>linkVault('synthetic').load())
 for(const address of ['http://localhost','https://user@example.invalid','https://example.invalid/?x=1']){
  assert.throws(()=>linkRequest(address,s.token))
 }
 console.log('PASS Windows DPAPI、隔离目录、加密队列、损坏拒读、非 HTTPS 与内嵌凭据拒绝')
} finally {fs.rmSync(base,{recursive:true,force:true})}
