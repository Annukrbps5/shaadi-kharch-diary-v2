const assert=require('node:assert/strict');
const crypto=require('node:crypto');
const {execFileSync}=require('node:child_process');
const base=process.env.API_URL;
const key=process.env.ANON_KEY;
assert.match(base,/^http:\/\/127\.0\.0\.1:/);
const password='Fixture-'+crypto.randomUUID();
function sql(q){return execFileSync('psql',[process.env.DB_URL,'-XAt','-v','ON_ERROR_STOP=1','-c',q],{encoding:'utf8'}).trim();}
async function request(path,body,token,expected=200,method=body===undefined?'GET':'POST',extra={}) {
 const r=await fetch(base+path,{method,headers:{apikey:key,...(token?{Authorization:'Bearer '+token}:{}),'Content-Type':'application/json',...extra},body:body===undefined?undefined:JSON.stringify(body)});
 if(![].concat(expected).includes(r.status)){const data=await r.json().catch(()=>({}));throw Error(method+' '+path+' returned '+r.status+' '+(data.msg||data.message||data.error_code||''));}
 return r.status===204?null:r.json().catch(()=>null);
}
const rpc=(op,a,token,expected)=>request('/rest/v1/rpc/vk_api',{op,a:a||{}},token,expected);
function totp(secret){
 const alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
 const bits=secret.replace(/=+$/,'').split('').map(c=>alphabet.indexOf(c).toString(2).padStart(5,'0')).join('');
 const bytes=Buffer.from(bits.match(/.{8}/g).map(b=>parseInt(b,2)));const t=Buffer.alloc(8);t.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));
 const hash=crypto.createHmac('sha1',bytes).update(t).digest(),i=hash[19]&15;
 return String((hash.readUInt32BE(i)&0x7fffffff)%1000000).padStart(6,'0');
}
(async()=>{
 const email='qa-owner@example.com', adminMail='qa-staff@example.com';
 const user=await request('/auth/v1/signup',{email,password,data:{full_name:'Test Owner'}},null,[200,201]);
 const staff=await request('/auth/v1/signup',{email:adminMail,password},null,[200,201]);
 assert.ok(user.user.id&&staff.user.id);
 sql("insert into vk.staff values ('"+staff.user.id+"','super_admin')");
 const connect=acct=>rpc('connect',{installation:crypto.randomUUID(),label:'CI Browser'},acct.access_token);
 await connect(user);await connect(staff);
 await rpc('users',{},user.access_token,403);await rpc('users',{},staff.access_token,403);
 const factor=await request('/auth/v1/factors',{factor_type:'totp',friendly_name:'CI authenticator'},staff.access_token,[200,201]);
 const challenge=await request('/auth/v1/factors/'+factor.id+'/challenge',{},staff.access_token,[200,201]);
 const elevated=await request('/auth/v1/factors/'+factor.id+'/verify',{challenge_id:challenge.id,code:totp(factor.totp.secret)},staff.access_token);
 assert.ok(elevated.access_token);
 const users=await rpc('users',{},elevated.access_token);assert.ok(users.some(u=>u.id===user.user.id));
 const diary={people:[],loans:[],entries:[],budget:300};
 await request('/rest/v1/diary_backups',{user_id:user.user.id,payload:diary},user.access_token,201);
 const own=await request('/rest/v1/diary_backups?select=payload',undefined,user.access_token);assert.equal(own[0].payload.budget,300);
 const others=await request('/rest/v1/diary_backups?select=payload',undefined,elevated.access_token);assert.equal(others.length,0);
 await rpc('backup_now',{},user.access_token);
 const id=crypto.randomUUID();await rpc('add_gift',{id,guest:'QA',paise:1050,direction:'received',date:'2026-12-01'},user.access_token);
 assert.equal((await rpc('gifts',{},user.access_token))[0].amount,1050);
 const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAOOhA4QAAAAASUVORK5CYII=','base64');
 const object='/storage/v1/object/vivah-expense-bills/'+user.user.id+'/fixture.png';
 const saved=await fetch(base+object,{method:'POST',headers:{apikey:key,Authorization:'Bearer '+user.access_token,'Content-Type':'image/png'},body:png});assert.ok(saved.ok,'private file upload: '+saved.status);
 const read=await fetch(base+object,{headers:{apikey:key,Authorization:'Bearer '+user.access_token}});assert.deepEqual(Buffer.from(await read.arrayBuffer()),png);
 const denied=await fetch(base+object,{headers:{apikey:key,Authorization:'Bearer '+elevated.access_token}});assert.ok(!denied.ok);
 const created=await request('/functions/v1/vivah-admin-identity',{id:crypto.randomUUID(),operation:'create',reason:'Isolated onboarding',name:'Phone fixture',phone:'+919000000007',password},elevated.access_token);
 assert.ok(created.user);
 const phone=await request('/functions/v1/vivah-mobile-login',{phone:'+919000000007',password},null,200,'POST',{Origin:'https://appassets.androidplatform.net'});
 assert.equal(phone.user.id,created.user);
 await request('/functions/v1/vivah-admin-identity',{id:crypto.randomUUID(),operation:'reset',target:created.user,password:'New-'+password,reason:'Isolated recovery'},elevated.access_token);
 await rpc('account_status',{owner:user.user.id,status:'blocked',reason:'Access revoked in test'},elevated.access_token);
 await rpc('context',{},user.access_token,403);
 // RLS also applies to an already-issued access token.
 assert.deepEqual(await request('/rest/v1/diary_backups?select=payload',undefined,user.access_token),[]);
 console.log('Real Auth, TOTP, PostgREST, sessions, private Storage and admin identity checks passed.');
})().catch(e=>{console.error(e.message);process.exitCode=1});
