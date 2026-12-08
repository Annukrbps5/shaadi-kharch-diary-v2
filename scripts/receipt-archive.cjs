'use strict';
// Database dumps contain object metadata. This companion archive preserves the private receipt files.
const fs=require('node:fs/promises');
const path=require('node:path');
const {randomBytes,createCipheriv,createDecipheriv,createHash}=require('node:crypto');
const key=Buffer.from(process.env.VK_ARCHIVE_KEY||'','base64');
const base=(process.env.VK_STORAGE_URL||'').replace(/\/$/,'');
const service=process.env.VK_STORAGE_SERVICE_KEY;
const source=process.env.VK_SOURCE_BUCKET||'vivah-expense-bills';
if(!['vivah-expense-bills','vivah-wedding-documents'].includes(source))throw Error('Unknown Vivah attachment bucket');
const archive=path.resolve(process.argv[3]||'');
const seal=(label,bytes)=>{
 const iv=randomBytes(12),cipher=createCipheriv('aes-256-gcm',key,iv);cipher.setAAD(Buffer.from(label));
 const ciphertext=Buffer.concat([cipher.update(bytes),cipher.final()]);return Buffer.concat([iv,cipher.getAuthTag(),ciphertext]);
};
function unseal(label,bytes){
 const cipher=createDecipheriv('aes-256-gcm',key,bytes.subarray(0,12));cipher.setAAD(Buffer.from(label));cipher.setAuthTag(bytes.subarray(12,28));
 return Buffer.concat([cipher.update(bytes.subarray(28)),cipher.final()]);
}
const hash=b=>createHash('sha256').update(b).digest('hex');
function objectPath(bucket,name){return '/storage/v1/object/'+encodeURIComponent(bucket)+'/'+name.split('/').map(encodeURIComponent).join('/')}
async function storage(route,options={}){
 const r=await fetch(base+route,{...options,headers:{apikey:service,Authorization:'Bearer '+service,...options.headers}});
 if(!r.ok)throw Error('Storage request failed ('+r.status+')');return r;
}
async function take(){
 await fs.mkdir(archive,{recursive:false,mode:0o700});
 const items=[];const generation=randomBytes(16).toString('hex');
 async function visit(prefix){
  let offset=0;
  for(;;){
   const batch=await(await storage('/storage/v1/object/list/'+source,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({prefix,limit:100,offset,sortBy:{column:'name',order:'asc'}})})).json();
   for(const item of batch){
    const name=prefix?prefix+'/'+item.name:item.name;
    if(!item.id){await visit(name);continue}
    const bytes=Buffer.from(await(await storage(objectPath(source,name))).arrayBuffer());
    if(item.metadata?.size!=null && Number(item.metadata.size)!==bytes.length)throw Error('Receipt changed while archiving. Repeat into a new directory.');
    const index=items.length, digest=hash(bytes);
    await fs.writeFile(path.join(archive,index+'.gcm'),seal(generation+'/'+index,bytes),{mode:0o600,flag:'wx'});
    items.push({name,index,size:bytes.length,sha256:digest,type:item.metadata?.mimetype||'application/octet-stream'});
   }
   if(batch.length<100)break;offset+=batch.length;
  }
 }
 await visit('');
 const manifest={version:1,generation,created_at:new Date().toISOString(),source_origin:new URL(base).origin,source,items};
 // Write the manifest last. A partial backup can never pass verification.
 await fs.writeFile(path.join(archive,'manifest.gcm'),seal('vivah-receipts-v1',Buffer.from(JSON.stringify(manifest))),{mode:0o600,flag:'wx'});
 return items.length;
}
async function verify(target){
 const manifest=JSON.parse(unseal('vivah-receipts-v1',await fs.readFile(path.join(archive,'manifest.gcm'))));
 if(manifest.version!==1||!Array.isArray(manifest.items))throw Error('Unsupported receipt archive');
 if(target){
  if(!/^[a-z0-9-]{2,60}$/.test(target)||target===manifest.source && new URL(base).origin===manifest.source_origin)throw Error('Choose a distinct recovery bucket or project');
  const bucket=await(await storage('/storage/v1/bucket/'+target)).json();if(bucket.public!==false)throw Error('Recovery bucket must be private');
 }
 async function get(item){
  const data=unseal(manifest.generation+'/'+item.index,await fs.readFile(path.join(archive,item.index+'.gcm')));
  if(data.length!==item.size||hash(data)!==item.sha256)throw Error('Receipt integrity check failed');return data;
 }
 for(const item of manifest.items)await get(item);
 if(target){for(const item of manifest.items){
   const data=await get(item),route=objectPath(target,item.name);
   // The destination may already contain an identical object after an interrupted restore.
   const probe=await fetch(base+route,{headers:{apikey:service,Authorization:'Bearer '+service}});
   if(probe.ok){if(hash(Buffer.from(await probe.arrayBuffer()))!==item.sha256)throw Error('Recovery object conflict');continue}
   if(![400,404].includes(probe.status))throw Error('Cannot inspect recovery destination');
   await storage(route,{method:'POST',headers:{'Content-Type':item.type,'x-upsert':'false'},body:data});
   if(hash(Buffer.from(await(await storage(route)).arrayBuffer()))!==item.sha256)throw Error('Restored receipt verification failed');
  }}
 return manifest.items.length;
}
(async()=>{
 const mode=process.argv[2];if(key.length!==32||!process.argv[3])throw Error('Supply a 32-byte archive key and a dedicated directory');
 if(mode!=='verify' && (!service||!/^https:\/\//.test(base)&&!/^http:\/\/127\.0\.0\.1:\d+$/.test(base)))throw Error('Configure the storage project securely');
 let count;if(mode==='backup')count=await take();else if(mode==='verify')count=await verify();else if(mode==='restore'&&process.env.VK_RECOVERY_BUCKET)count=await verify(process.env.VK_RECOVERY_BUCKET);else throw Error('Use backup, verify, or restore with a recovery bucket');
 console.log('Receipt archive '+mode+' passed ('+count+' objects).');
})().catch(e=>{console.error(e.message);process.exitCode=1});