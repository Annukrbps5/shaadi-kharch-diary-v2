'use strict';
window.Vivah = (() => {
  const cfg=window.DIARY_CLOUD || {};
  const local=cfg.local===true && /^http:\/\/127\.0\.0\.1:\d+$/.test(cfg.url);
  const ready=(/^https:\/\/[a-z0-9-]+\.supabase\.co$/i.test(cfg.url) || local) &&
    (/^sb_publishable_[a-z0-9_-]+$/i.test(cfg.publishableKey) || local && /^eyJ/.test(cfg.publishableKey));
  const sessionKey='shaadiDiarySession_v1';
  const getSession=()=>JSON.parse(sessionStorage.getItem(sessionKey)||'null');
  const saveSession=s=>sessionStorage.setItem(sessionKey,JSON.stringify(s));
  const lang=()=>localStorage.getItem('vivah.language')==='en'?'en':'hi';
  const tr=(hi,en)=>lang()==='en'?en:hi;
  const id=()=>crypto.randomUUID();
  let refresh;
  async function fresh(session=getSession()){
    if(session?.refresh_token && Number(session.expires_at)*1000<Date.now()+30000){
      refresh ||= api('/auth/v1/token?grant_type=refresh_token',{refresh_token:session.refresh_token},null).then(s=>{saveSession(s);return s}).finally(()=>{refresh=null});
      return refresh;
    }
    return session;
  }
  async function api(path,body,session=getSession(),method=body===undefined?'GET':'POST'){
    if(!ready)throw Error(tr('इस टेस्ट साइट का डेटाबेस अभी जुड़ा नहीं है।','A test database has not been connected.'));
    if(session)session=await fresh(session);
    const headers={apikey:cfg.publishableKey};
    if(session)headers.Authorization='Bearer '+session.access_token;
    if(body!==undefined)headers['Content-Type']='application/json';
    const response=await fetch(cfg.url+path,{method,headers,cache:'no-store',body:body===undefined?undefined:JSON.stringify(body)});
    const value=await response.json().catch(()=>null);
    if(!response.ok){
      const error=Error(value?.message || value?.msg || value?.error_description || tr('अनुरोध पूरा नहीं हुआ।','Request failed.'));
      error.status=response.status; error.code=value?.code; throw error;
    }
    return value;
  }
  const rpc=(op,a={},s)=>api('/rest/v1/rpc/vk_api',{op,a},s);
  async function blob(path,file){
    await rpc('context');const session=getSession(),headers={apikey:cfg.publishableKey,Authorization:'Bearer '+session.access_token};
    if(file)headers['Content-Type']='application/pdf';
    const r=await fetch(cfg.url+path,{method:file?'POST':'GET',headers,body:file,cache:'no-store'});
    if(file && r.status===400){const err=await r.json().catch(()=>({}));if(err.error==='Duplicate'||err.statusCode==='409'){
      const old=await blob(path);if(old.size===file.size){const digest=async b=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',await b.arrayBuffer()))).join(',');if(await digest(old)===await digest(file))return}
    }}
    if(!r.ok)throw Error(tr('दस्तावेज़ का अनुरोध पूरा नहीं हुआ।','Document request failed.'));if(!file)return r.blob();
  }
  function connect(s){
    let installation=localStorage.getItem('vivah.installation');
    if(!installation){installation=id();localStorage.setItem('vivah.installation',installation)}
    const label=window.DiaryAndroid?'Android app':navigator.userAgentData?.platform || navigator.platform || 'Web browser';
    return rpc('connect',{installation,label},s);
  }
  function activeWedding(user){return sessionStorage.getItem('vivah.wedding.'+user)||user}
  function wedding(user,w){sessionStorage.setItem('vivah.wedding.'+user,w)}
  function allow(ctx,key){return ctx?.settings?.modules?.[key]!==false && ctx?.rules?.[key]!==false}
  function apply(settings={}){
    const mode=localStorage.getItem('vivah.theme') || settings.defaultTheme || 'system';
    const dark= mode==='dark'||(mode==='system' && matchMedia('(prefers-color-scheme: dark)').matches);
    document.documentElement.dataset.theme=dark?'dark':'light';document.documentElement.lang=lang();
    if(/^#[a-f0-9]{6}$/i.test(settings.accent||'')){
      const style=document.documentElement.style;style.setProperty('--vk-accent',settings.accent);
      const [r,g,b]=settings.accent.slice(1).match(/../g).map(h=>parseInt(h,16)/255).map(n=>n<=.04045?n/12.92:((n+.055)/1.055)**2.4);
      style.setProperty('--vk-on-accent',.2126*r+.7152*g+.0722*b>.179?'#171117':'#ffffff');
    }
    if(settings.brand){for(const e of document.querySelectorAll('[data-brand],.brandcopy h1,.wedding-cover h1'))e.textContent=settings.brand}
    if(/^data:image\/(png|jpeg|webp);base64,/i.test(settings.logo||''))for(const e of document.querySelectorAll('[data-logo],.brandmark img'))e.src=settings.logo;
    for(const e of document.querySelectorAll('[data-hi][data-en]'))e.textContent=tr(e.dataset.hi,e.dataset.en);
  }
  async function protectedLink(page){if(!['admin','account'].includes(page))return;if(window.flushDiaryBeforeNavigation && !await window.flushDiaryBeforeNavigation())return;location.assign(page+'.html')}
  function login(page){sessionStorage.setItem('vivah.return',page);location.replace('index.html')}
  let errorSent=false;
  window.addEventListener('error',()=>{if(errorSent||!getSession())return;errorSent=true;rpc('report_error',{screen:document.body?.dataset.portal||'diary',kind:'render'}).catch(()=>{});setTimeout(()=>{errorSent=false},60000)});
  return {ready,api,fresh,blob,rpc,connect,getSession,saveSession,activeWedding,wedding,allow,apply,protectedLink,login,lang,tr,id,sessionKey};
})();