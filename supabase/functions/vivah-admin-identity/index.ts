// Server-only GoTrue administration. The requesting user's actual JWT authorises every intent in Postgres.
const url = Deno.env.get('SUPABASE_URL')!;
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const anon = Deno.env.get('SUPABASE_ANON_KEY')!;
const api = (route:string, token:string, key:string, body:unknown, method='POST') => fetch(url+route,{method,
  headers:{Authorization:'Bearer '+token,apikey:key,'Content-Type':'application/json'},body:JSON.stringify(body)});
Deno.serve(async req=>{
 const origin=req.headers.get('Origin')||'';
 const headers={'Content-Type':'application/json','Cache-Control':'no-store','Access-Control-Allow-Origin':origin||'*',
  'Vary':'Origin','Access-Control-Allow-Headers':'authorization,apikey,content-type','Access-Control-Allow-Methods':'POST, OPTIONS'};
 const reply=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers});
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply(405,{message:'POST required'});
 const token=req.headers.get('Authorization')?.match(/^Bearer (.+)$/i)?.[1];
 if(!token)return reply(401,{message:'Sign in required'});
 try{
  const a=await req.json();
  const operation=a.operation;
  if(!['create','update','reset'].includes(operation))return reply(400,{message:'Invalid operation'});
  const requested:Record<string,string>={};
  const payload:Record<string,unknown>={};
  const id=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
  if(!id.test(a.id)|| (operation!=='create'&&!id.test(a.target)))return reply(400,{message:'Invalid ID'});
  if(operation!=='reset'){
   if(a.name){requested.name=String(a.name).trim().slice(0,80);payload.user_metadata={full_name:requested.name};}
   if(a.email){requested.email=String(a.email).trim().toLowerCase();if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(requested.email)||requested.email.endsWith('@mobile.shaadi-kharch-diary-three.vercel.app'))return reply(400,{message:'Invalid email'});payload.email=requested.email;payload.email_confirm=true;}
   if(a.phone){requested.phone=String(a.phone).trim();if(!/^\+[1-9][0-9]{7,14}$/.test(requested.phone))return reply(400,{message:'Use international phone format'});payload.phone=requested.phone;payload.phone_confirm=true;}
   if(operation==='create'&&(!requested.name||(!requested.email&&!requested.phone)))return reply(400,{message:'Name and a mobile or email are required'});
   if(operation==='update'&&!Object.keys(requested).length)return reply(400,{message:'Choose a field to update'});
  }
  if(operation!=='update'){
   if(typeof a.password!=='string'||a.password.length<12||a.password.length>128)return reply(400,{message:'New password must be 12–128 characters'});
   payload.password=a.password;
  }
  const pre=await api('/rest/v1/rpc/vk_api',token,anon,{op:'identity_begin',a:{id:a.id,operation,target:operation==='create'?null:a.target,reason:a.reason,requested}});
  if(!pre.ok)return reply(pre.status,{message:'Authorisation or validation failed. Check MFA, account and reason.'});
  const intent=await pre.json();
  if(requested.phone&&!requested.email&&(operation==='create'||String(intent.before?.email||'').endsWith('@mobile.shaadi-kharch-diary-three.vercel.app'))){
   payload.email='number-'+requested.phone.slice(1)+'@mobile.shaadi-kharch-diary-three.vercel.app';payload.email_confirm=true;
  }
  if(operation==='create')payload.app_metadata={vivah_admin_job:a.id};
  const resp=await api('/auth/v1/admin/users'+(operation==='create'?'':'/'+a.target),service,service,payload,operation==='create'?'POST':'PUT');
  const result=await resp.json();
  const user=resp.ok?(result.id||result.user?.id):null;
  const finish=await api('/rest/v1/rpc/vk_identity_finish',service,service,{job_id:a.id,who:user,ok:resp.ok});
  if(!finish.ok)return reply(503,{message:'Identity request requires reconciliation. Check the audit before retrying.',job:a.id});
  return resp.ok?reply(200,{user,job:a.id}):reply(400,{message:'Auth rejected the change. Check for a duplicate contact or invalid input.',job:a.id});
 }catch{return reply(503,{message:'Identity result unavailable. Check the request history before retrying.'});}
});
