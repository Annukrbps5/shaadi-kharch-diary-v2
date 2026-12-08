'use strict';
window.Portal=(()=>{
  const V=Vivah;
  const label=value=>{const [hi,en]=String(value??'').split('|');return V.tr(hi,en||hi)};
  const el=(tag,value,cls)=>{const node=document.createElement(tag);if(value!==undefined)node.textContent=value;if(cls)node.className=cls;return node};
  const $=s=>document.querySelector(s);
  const pages=new Map();let ctx,current,pane;const admin=document.body.dataset.portal==='admin';
  function feedback(message,error=false){const dest=$('#feedback');dest.textContent=message || '';dest.dataset.error=String(error)}
  function fail(e){if(e instanceof TypeError && V.getSession()) V.rpc('report_error',{screen:admin?'admin':'account',kind:'network'}).catch(()=>{});feedback(e.message||String(e),true);if(e.status===401){sessionStorage.removeItem(V.sessionKey);V.login(admin?'admin':'account')}}
  function button(title,fn,cls){const b=el('button',label(title),cls);b.type='button';b.onclick=async()=>{if(b.disabled)return;b.disabled=true;try{await fn()}catch(e){fail(e)}finally{b.disabled=false}};return b}
  const amount=p=>new Intl.NumberFormat(V.lang()==='hi'?'hi-IN':'en-IN',{style:'currency',currency:'INR'}).format(Number(p||0)/100);
  const date=d=>d?new Date(d).toLocaleString(V.lang()==='hi'?'hi-IN':'en-IN'):'—';
  const today=()=>new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,10);
  const id=V.id;
  const paise=v=>{if(!/^\d+(\.\d{1,2})?$/.test(String(v)))throw Error(label('सही रकम भरें (अधिकतम दो दशमलव)|Enter an amount with up to two decimal places'));const [whole,frac='']=String(v).split('.');const n=Number(whole)*100+Number(frac.padEnd(2,'0'));if(!Number.isSafeInteger(n))throw Error('Amount is too large');return n};
  const perm=k=>ctx.permissions.includes('*')||ctx.permissions.includes(k);
  const allowed=k=>V.allow(ctx,k);
  const section=(key,title,render,visible=()=>true)=>pages.set(key,{key,title,render,visible});
  function card(parent,title,cls='vk-card vk-stack'){const n=el('section',undefined,cls);if(title)n.append(el('h3',label(title)));parent.append(n);return n}
  function fold(parent,title){const n=el('details',undefined,'vk-sheet');n.append(el('summary',label(title)));parent.append(n);return n}
  function text(parent,value){parent.append(el('p',value,'vk-muted'))}
  function row(parent,title,detail,...actions){const n=el('article',undefined,'vk-record'),d=el('div');d.append(el('strong',title),el('small',detail));n.append(d);if(actions.length){const box=el('div',undefined,'vk-actions');box.append(...actions);n.append(box)}parent.append(n);return n}
  function empty(parent,items){if(!items?.length)text(parent,label('अभी कोई रिकॉर्ड नहीं है।|No records yet.'))}
  function field(key,title,type='text',value='',options=null,required=true){return {key,title,type,value,options,required}}
  const reason=()=>field('reason','बदलाव का कारण|Reason for change','textarea');
  function form(parent,title,fields,fn,submit='सेव करें|Save'){
    const box=title?fold(parent,title):parent;
    const node=el('form',undefined,'vk-form');box.append(node);
    for(const f of fields){
      const lab=el('label');lab.append(el('span',label(f.title)));
      const input=el(f.options?'select':f.type==='textarea'?'textarea':'input');
      if(f.options){for(const item of f.options){const [key,caption]=Array.isArray(item)?item:[item,item];input.add(new Option(label(caption),key))}}
      else if(f.type!=='textarea')input.type=f.type==='money'?'number':f.type;
      if(f.type==='number'||f.type==='money'){input.step=f.type==='money'?'0.01':'1';input.min='0'}
      if(f.type==='password')input.autocomplete='new-password';
      if(f.type==='file')input.accept='image/png,image/jpeg,image/webp';
      if(f.type==='pdf'){input.type='file';input.accept='application/pdf,.pdf';}
      input.name=f.key;input.required=f.required;
      if(f.value!==null && f.value!==undefined && !['pdf','file'].includes(f.type))input.value=String(f.value);
      lab.append(input);node.append(lab);
    }
    const controls=el('div',undefined,'vk-actions'),action=el('button',label(submit),'primary'),msg=el('small','','vk-feedback');
    action.type='submit';controls.append(action);node.append(controls,msg);msg.setAttribute('role','status');
    let signature,request;
    node.onsubmit=async event=>{event.preventDefault();if(action.disabled)return;action.disabled=true;msg.textContent=label('सेव हो रहा है…|Working…');
      try{
        const a=Object.fromEntries(new FormData(node));
        const bytes=new TextEncoder().encode(JSON.stringify(a,(_,v)=>v instanceof File?[v.name,v.size,v.lastModified]:v));
        const sig=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))).join(',');
        if(sig!==signature){signature=sig;request=id()}
        await fn(a,request,node);msg.textContent=label('पूरा हुआ।|Done.');signature=null;request=null;
      }catch(e){msg.textContent=e.message;fail(e)}finally{action.disabled=false}
    };return node;
  }
  const write=(op,a,key)=>V.rpc(op,{...a,request_id:key||id()});
  async function open(key){
    const item=pages.get(key);if(!item||!item.visible())return;
    current=key;const newPane=el('div',undefined,'vk-stack');pane=newPane;$('#content').replaceChildren(newPane);
    $('#heading').textContent=label(item.title);for(const b of $('#sections').children)b.setAttribute('aria-current',b.dataset.page===key?'page':'false');
    history.replaceState(null,'','#'+key);feedback(label('लोड हो रहा है…|Loading…'));
    try{await item.render(newPane);if(pane===newPane)feedback('')}
    catch(e){if(pane===newPane)fail(e)}
  }
  function nav(){const sections=$('#sections');sections.replaceChildren();for(const p of pages.values()){if(p.visible()){const b=button(p.title,()=>open(p.key));b.dataset.page=p.key;sections.append(b)}}}
  async function begin(){
    V.apply();if(!V.getSession()){V.login(admin?'admin':'account');return}
    try{ctx=await V.connect(V.getSession());V.apply(ctx.settings);
      if(admin&&!ctx.staff)throw Error(label('इस खाते को एडमिन पहुँच नहीं दी गई है।|This account has no administrative role.'));
      if(admin&&!ctx.permissions.length){await verifyAdmin();return}
      nav();const key=location.hash.slice(1);await open(pages.get(key)?.visible()?key:[...pages.values()].find(p=>p.visible())?.key);
    }catch(e){fail(e)}
  }
  async function verifyAdmin(){
    $('#heading').textContent=label('एडमिन सत्यापन|Administrator verification');
    const box=card($('#content'),'ऑथेंटिकेटर ऐप|Authenticator app');const user=await V.api('/auth/v1/user');
    const factors=user.factors?.filter(f=>f.factor_type==='totp'&&f.status==='verified')||[];
    const challengeForm=(choices)=>{
      form(box,null,[field('factor','ऑथेंटिकेटर|Authenticator','text',choices[0].id,choices.map(x=>[x.id,x.friendly_name||'Authenticator'])),field('code','ऐप का 6 अंकों का कोड|6-digit authenticator code')],async a=>{
        const root='/auth/v1/factors/'+encodeURIComponent(a.factor);
        const challenge=await V.api(root+'/challenge',{});const elevated=await V.api(root+'/verify',{challenge_id:challenge.id,code:a.code.trim()});
        const s=V.getSession();V.saveSession({...s,...elevated,user:elevated.user||s.user});location.reload();
      },'सत्यापन करें|Verify');
    };
    if(factors.length){challengeForm(factors);return}
    const add=button('ऑथेंटिकेटर जोड़ें|Set up authenticator',async()=>{
      const f=await V.api('/auth/v1/factors',{factor_type:'totp',friendly_name:'Vivah Khata '+new Date().toISOString().slice(0,16)});
      add.remove();text(box,label('सेटअप कुंजी अपने ऑथेंटिकेटर ऐप में दर्ज करें।|Enter this setup key in your authenticator app.'));box.append(el('code',f.totp.secret));challengeForm([f]);
    },'primary');box.append(add);
  }
  function options(items){return items.map(i=>Array.isArray(i)?i:[i,i])}
  const api=V.rpc;
  async function tickets(root){
    if(!admin)form(root,'नई सहायता अनुरोध|New support request',[field('kind','प्रकार|Type','', 'support',[['support','सहायता|Support'],['complaint','शिकायत|Complaint'],['bug','समस्या|Bug'],['feature','सुझाव|Feature request'],['deletion','खाता हटाने का अनुरोध|Account deletion request'],['recovery','खाता बहाली अनुरोध|Recovery request']]),field('subject','विषय|Subject'),field('priority','प्राथमिकता|Priority','','normal',['normal','high','urgent']),field('body','विवरण|Details','textarea')],async(a,key)=>{await write('open_ticket',{...a,ticket:key},key);await open(current)});
    const list=card(root,'अनुरोध|Requests'),items=await api('tickets',{console:admin});empty(list,items);
    for(const t of items){row(list,t.subject,[t.kind,t.priority,t.status,date(t.updated_at)].join(' · '),button('बातचीत|Conversation',async()=>{
      root.querySelector('.vk-thread')?.remove();const chat=card(root,t.subject,'vk-card vk-stack vk-thread');
      for(const r of await api('ticket_thread',{ticket:t.id,console:admin}))row(chat,r.staff?label('सहायता टीम|Support team'):label('खाताधारक|Account holder'),r.body+'\n'+date(r.created_at));
      form(chat,null,[field('body','जवाब|Reply','textarea')],async(a,key)=>{await write('reply',{...a,id:key,ticket:t.id,console:admin},key);await open(current)},'जवाब भेजें|Send reply');
      if(admin)form(chat,'स्थिति बदलें|Change status',[field('status','स्थिति|Status','',t.status,['pending','resolved']),field('priority','प्राथमिकता|Priority','',t.priority,['normal','high','urgent']),reason()],async(a,key)=>{await write('ticket_status',{...a,ticket:t.id,console:true},key);await open(current)});
      chat.scrollIntoView({block:'start'});
    }))}
  }
  async function invoices(root,owner){
    const list=card(root,'चालान|Invoices');const items=await api('invoices',{owner,console:admin});empty(list,items);
    for(const i of items){row(list,'VK-'+i.number+' · '+i.item,amount(i.subtotal-i.discount)+' · '+label('बाकी|Due')+' '+amount(i.subtotal-i.discount-i.paid),button('चालान देखें|View invoice',async()=>{
      const data=await api('invoice_detail',{invoice:i.id,console:admin});const previous=root.querySelector('.vk-invoice');previous?.remove();
      const sheet=card(root,(ctx.settings.brand||'Vivah Khata')+' · VK-'+i.number,'vk-card vk-stack vk-invoice');
      text(sheet,i.item+' · '+date(i.issued_at));if(i.due_at)text(sheet,label('देय तारीख|Due date')+' '+i.due_at);
      for(const [t,v] of [['मूल्य|Subtotal',i.subtotal],['छूट|Discount',i.discount],['कुल|Invoice total',i.subtotal-i.discount],['चुकाया|Net paid',i.paid],['बाकी|Balance',i.subtotal-i.discount-i.paid]])row(sheet,label(t),amount(v));
      for(const p of data.payments)row(sheet,p.kind==='refund'?label('वापसी|Refund'):label('भुगतान|Payment'),amount(p.amount)+' · '+p.reference+' · '+date(p.created_at));
      sheet.append(button('प्रिंट / PDF|Print / PDF',()=>window.DiaryAndroid?DiaryAndroid.printReport():window.print()));
      if(admin){form(sheet,'भुगतान या रिफंड|Record payment or refund',[field('kind','लेनदेन|Transaction','','take_payment',[['take_payment','भुगतान|Payment'],['refund','रिफंड|Refund']]),field('amount','रकम (₹)|Amount (₹)','money'),field('reference','भुगतान संदर्भ|Payment reference'),reason()],async(a,key)=>{await write(a.kind,{id:key,invoice:i.id,reason:a.reason,reference:a.reference,paise:paise(a.amount)},key);await open(current)})}
      sheet.scrollIntoView({block:'start'});
    }))}
  }
  async function recheck(){
    if(!ctx||document.hidden)return;
    try{const fresh=await V.rpc('context');
      if(admin&&(!fresh.staff||JSON.stringify(fresh.permissions)!==JSON.stringify(ctx.permissions))){$('#workspace').replaceChildren();location.reload();return}
      ctx=fresh;
    }catch(e){if(e.status===401||e.status===403){$('#workspace').replaceChildren();sessionStorage.removeItem(V.sessionKey);V.login(admin?'admin':'account')}}
  }
  document.addEventListener('visibilitychange',recheck);setInterval(recheck,45000);
  return {V,label,el,$,feedback,fail,button,amount,date,today,id,paise,perm,allowed,section,card,fold,text,row,empty,field,reason,form,write,open,nav,begin,options,api,tickets,invoices,
    ctx:()=>ctx,current:()=>current,refresh:async()=>{ctx=await V.rpc('context');V.apply(ctx.settings);nav();return open(current)}};
})();