'use strict';
const assert=require('node:assert/strict');
const {chromium}=require('playwright-core');
const {createServer}=require('node:http');
const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const {execFileSync}=require('node:child_process');
const db=process.env.DB_URL, api=process.env.API_URL, key=process.env.ANON_KEY;
assert.match(api,/^http:\/\/127\.0\.0\.1:/);
const root=path.resolve('web');
const mime={'.html':'text/html','.css':'text/css','.js':'application/javascript','.webp':'image/webp','.png':'image/png'};
const server=createServer((req,res)=>{const file=path.resolve(root,'.'+new URL(req.url,'http://localhost').pathname.replace(/^\/$/,'/index.html'));if(!file.startsWith(root+path.sep)||!fs.existsSync(file)){res.writeHead(404).end();return}res.writeHead(200,{'Content-Type':(mime[path.extname(file)]||'application/octet-stream')+'; charset=utf-8'});fs.createReadStream(file).pipe(res)});
const password='Qa-'+crypto.randomUUID();
const email='browser-owner@example.com',staffEmail='browser-admin@example.com';
const addr='http://localhost:3000';
const dbQuery=q=>execFileSync('psql',[db,'-XAt','-v','ON_ERROR_STOP=1','-c',q],{encoding:'utf8'}).trim();
function otp(secret){const alphabet='ABCDEFGHIJKLMNOPQRSTUVWXYZ234567',bits=[...secret].map(c=>alphabet.indexOf(c).toString(2).padStart(5,'0')).join('');
 const bytes=Buffer.from(bits.match(/.{8}/g).map(x=>parseInt(x,2))),t=Buffer.alloc(8);t.writeBigUInt64BE(BigInt(Math.floor(Date.now()/30000)));
 const h=crypto.createHmac('sha1',bytes).update(t).digest();return String((h.readUInt32BE(h[19]&15)&0x7fffffff)%1000000).padStart(6,'0')}
async function wait(page,fn,arg){await page.waitForFunction(fn,arg,{timeout:22000})}
async function login(page,mail,signup=false){
 await page.goto(addr+'/index.html');if(signup){await page.click('#accountToggle');await page.fill('#accountName','Browser test');await page.fill('#confirmPassword',password)}
 await page.click('#accountEmailToggle');await page.fill('#accountEmail',mail);await page.fill('#accountPassword',password);await page.click('#accountSubmit');
 await page.waitForSelector('#accountGate',{state:'hidden',timeout:20000});
}
async function wide(page){assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'page wider than viewport: '+new URL(page.url()).pathname)}
async function pick(page,section){await page.locator('nav [data-page="'+section+'"]').click();await wait(page,()=>document.getElementById('feedback').textContent==='')}
async function formBy(page,name){const f=page.locator('form').filter({has:page.locator('[name="'+name+'"]')}).first();await f.evaluate(n=>{const holder=n.closest('details');if(holder)holder.open=true});return f}
(async()=>{
 const serverReady=new Promise(r=>server.listen(3000,'127.0.0.1',r));await serverReady;
 const browser=await chromium.launch({executablePath:process.env.CHROME_BIN||'/usr/bin/google-chrome',args:['--no-sandbox']});
 const issues=[];const pages=[];function observe(p){pages.push(p);p.on('pageerror',e=>issues.push(e.message))}
 try{
 const mobile=await browser.newContext({viewport:{width:360,height:800},deviceScaleFactor:1}),desktop=await browser.newContext({viewport:{width:1366,height:900}});
 const first=await mobile.newPage();observe(first);await login(first,email,true);await wide(first);
 const id=await first.evaluate(()=>Vivah.getSession().user.id);
 await first.click('#accountCenter');await first.waitForSelector('[data-page="shagun"]');await wide(first);
 await pick(first,'shagun');const gift=await formBy(first,'guest');await gift.locator('[name=guest]').fill('Family');await gift.locator('[name=amount]').fill('101.25');await gift.locator('[type=submit]').click();
 await first.getByText(/Family.*101/).waitFor();await wide(first);
 await pick(first,'weddings');const add=first.locator('details').last();await add.locator('summary').click();await add.locator('[name=name]').fill('Second wedding');await add.locator('[type=submit]').click();
 const wedding=first.locator('.vk-record').filter({hasText:'Second wedding'});await wedding.locator('button').click();await first.waitForSelector('#accountGate',{state:'hidden'});
 await first.click('.nav [data-page=expense]');await first.fill('#eAmount','123.45');await first.locator('#expenseExtras summary').click();
 const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAOOhA4QAAAAASUVORK5CYII=','base64');
 await first.locator('#expenseBill').setInputFiles(['front.png','back.png'].map(name=>({name,mimeType:'image/png',buffer:png})));await first.click('#expenseSave');
 await wait(first,()=>db.entries.some(e=>e.amount===123.45&&e.billImages?.length===2));
 await wait(first,()=>document.querySelector('#diaryRefreshStatus').textContent.includes('सिंक'));
 for(let i=0;i<20 && dbQuery("select count(*) from public.vk_wedding_diaries where user_id='"+id+"' and jsonb_array_length(payload->'entries')=1")==='0';i++)await new Promise(r=>setTimeout(r,400));
 assert.equal(dbQuery("select count(*) from public.vk_wedding_diaries where user_id='"+id+"'"),'1');
 const second=await desktop.newPage();observe(second);await login(second,email);await wide(second);assert.equal(await second.evaluate(()=>db.entries.length),0);
 await second.click('#accountCenter');await second.locator('.vk-record').filter({hasText:'Second wedding'}).locator('button').click();
 await wait(second,()=>typeof db!=='undefined'&&db.entries.some(e=>e.amount===123.45));await second.click('.nav [data-page=expense]');
 await second.evaluate(()=>viewExpenseBill(db.entries[0].id));await wait(second,()=>document.getElementById('billDialog').open);await second.click('#billNext');await wait(second,()=>{const e=document.querySelector('#billDialog img');return e?.complete&&e.naturalWidth>0});await second.locator('#billDialog').evaluate(d=>d.close());
 await second.click('#accountCenter');await pick(second,'settings');const pref=await formBy(second,'language');await pref.locator('[name=language]').selectOption('en');await pref.locator('[name=theme]').selectOption('dark');await pref.locator('[type=submit]').click();
 await wait(second,()=>document.documentElement.lang==='en'&&document.documentElement.dataset.theme==='dark');await wide(second);
 await second.goto(addr+'/admin.html');await second.getByText('This account has no administrative role.').waitFor();assert.equal(await second.locator('#sections button').count(),0);
 const staffResp=await fetch(api+'/auth/v1/signup',{method:'POST',headers:{apikey:key,'Content-Type':'application/json'},body:JSON.stringify({email:staffEmail,password})});const staff=await staffResp.json();assert.ok(staff.user?.id);dbQuery("insert into vk.staff values('"+staff.user.id+"','super_admin')");
 const admin=await (await browser.newContext({viewport:{width:390,height:844}})).newPage();observe(admin);await login(admin,staffEmail);await admin.click('#adminOpen');await admin.locator('#content button').first().click();const secret=await admin.locator('#content code').innerText();const mfa=await formBy(admin,'code');await mfa.locator('[name=code]').fill(otp(secret));await mfa.locator('[type=submit]').click();await admin.locator('#sections [data-page=dashboard]').waitFor();
 await admin.locator('.vk-metric').first().click();await admin.locator('.vk-drill .vk-record').first().waitFor();await wide(admin);
 for(const k of ['users','roles','finance','billing','config','notices','tickets','usage','health','audit']){await pick(admin,k);await wide(admin)}
 await pick(admin,'users');const search=await formBy(admin,'q');await search.locator('[name=q]').fill(email);await search.locator('[type=submit]').click();await admin.locator('.vk-record').filter({hasText:email}).locator('button').first().click();await admin.locator('#selected-user').waitFor();
 const out=process.env.RUNNER_TEMP||'.';await admin.screenshot({path:path.join(out,'vivah-admin-mobile.png')});await second.goto(addr+'/account.html');await pick(second,'weddings');await second.screenshot({path:path.join(out,'vivah-account-desktop.png')});
 assert.deepEqual(issues,[]);console.log('Browser pass: signup, wedding isolation, multi-image bills, two-device sync, languages, themes, MFA, admin pages and responsive widths.');
 }catch(e){for(const p of pages){const msg=await p.locator('#feedback,#accountStatus,#cloudStatus,.vk-feedback').allTextContents().catch(()=>[]);console.error('Screen',new URL(p.url()).pathname,msg.filter(Boolean).slice(0,3).join(' / ').slice(0,240))}throw e}
 finally{await browser.close();await new Promise(r=>server.close(r))}
})().catch(e=>{console.error(e.message);process.exitCode=1});
