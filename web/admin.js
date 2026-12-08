'use strict';
(()=>{
 const P=Portal,{V,label,section,card,text,row,button,form,field,api,write,refresh,empty,amount,date,perm,reason}=P;
 const has=k=>()=>perm(k),optional=(k,t,type='text',v='')=>field(k,t,type,v,null,false);
 const choice=(k,t,values,v='')=>field(k,t,'',v,values);
 const permissions=['users.read','users.manage','health.repair','finance.read','finance.correct','billing.manage','support.manage','reports.read','config.edit','notify.send','health.read','audit.read'];
 const modules=['overview','expense','borrow','loan','repay','shagun','weddings','wallet','billing','reports','exports','backup','attachments'];
 const statuses=['active','inactive','suspended','blocked'];
 let target,filters={},offset=0;
 const json=v=>JSON.stringify(v??{},null,2);
 section('dashboard','स्थिति एक नज़र में|Overview',async root=>{
   const stats=await api('dashboard');const grid=P.el('div',undefined,'vk-grid');root.append(grid);
   const labels={users:'कुल खाते|All accounts',active:'सक्रिय खाते|Active accounts',inactive:'निष्क्रिय खाते|Inactive accounts',today:'आज पंजीकरण|Registrations today',month:'इस महीने पंजीकरण|Registrations this month',free:'मुफ़्त खाते|Free accounts',subscribed:'सक्रिय सदस्यता|Active subscriptions',expired:'समाप्त सदस्यता|Expired subscriptions',revenue_paise:'शुद्ध प्राप्ति|Net revenue',open_tickets:'खुले अनुरोध|Open tickets'};
   for(const [key,title] of Object.entries(labels)){const b=button(title,async()=>{
     const detail=await api('metric',{metric:key});root.querySelector('.vk-drill')?.remove();const panel=card(root,title,'vk-card vk-stack vk-drill');empty(panel,detail);for(const item of detail)row(panel,item.label,String(item.value));panel.scrollIntoView({block:'nearest'});
   },'vk-metric');b.append(P.el('strong',key==='revenue_paise'?amount(stats[key]):String(stats[key])));grid.append(b)}
 },has('reports.read'));
 function identity(parent,mode,user){
   const fields=mode==='reset'?[]:[field('name','नाम|Full name','text',user?.name||'',null,mode==='create'),optional('email','ईमेल|Email','email',user?.email?.includes('@mobile.')?'':user?.email||''),optional('phone','पूरा मोबाइल नंबर (+91…)|Mobile with country code (+91…)','tel',user?.phone||'')];
   if(mode!=='update')fields.push(field('password','नया पासवर्ड (कम से कम 12 अक्षर)|New password (at least 12 characters)','password'));
   fields.push(reason());
   form(parent,({create:'नया खाता|Create an account',update:'नाम और लॉगिन जानकारी|Edit login details',reset:'पासवर्ड बदलें|Reset password'})[mode],fields,async(a,key,node)=>{
     await V.api('/functions/v1/vivah-admin-identity',{...a,id:key,operation:mode,target:user?.id});node.reset();target=null;await refresh();
   });
 }
 function ruleFields(r={}){
   const arr=modules.map(m=>choice(m,m,[['','सामान्य नियम|Inherit'],['true','अनुमति|Allow'],['false','बंद|Restrict']],r[m]===undefined?'':String(r[m])));
   return arr.concat([['transactions','डायरी लेनदेन सीमा|Ledger transaction limit'],['storage_mb','बिल स्टोरेज (MB)|Receipt storage (MB)'],['devices','डिवाइस सीमा|Device limit'],['weddings_limit','शादी प्रोफ़ाइल सीमा|Wedding profile limit']].map(([k,t])=>optional(k,t,'number',r[k]??'')));
 }
 function rules(a){const out={};for(const k of [...modules,'transactions','storage_mb','devices','weddings_limit'])if(a[k]!==''&&a[k]!==undefined)out[k]=modules.includes(k)?a[k]==='true':Number(a[k]);return out}
 async function userDetails(root,u){
   const panel=card(root,u.name||u.email||u.id);const info=await api('user_detail',{owner:u.id});
   text(panel,[u.email,u.phone,u.id,date(u.created_at),u.status,u.plan].filter(Boolean).join(' · '));
   if(perm('users.manage')){
     identity(panel,'update',u);identity(panel,'reset',u);
     form(panel,'खाते की स्थिति|Account status',[choice('status','स्थिति|Status',statuses,u.status),reason()],async(a,key)=>{await write('account_status',{...a,owner:u.id},key);target=null;await refresh()});
     form(panel,'प्रोफ़ाइल विवरण|Profile details',[optional('city','शहर|City','text',info.profile.city),optional('note','नोट|Notes','textarea',info.profile.note),reason()],async(a,key)=>{await write('profile',{owner:u.id,profile:{...info.profile,city:a.city,note:a.note},reason:a.reason},key);await refresh()});
     form(panel,'व्यक्तिगत सुविधाएँ और सीमाएँ|Individual features & limits',[...ruleFields(info.overrides),optional('until','नियम की अंतिम तारीख|Override expiry','date',info.override_until?.slice(0,10)),reason()],async(a,key)=>{await write('overrides',{owner:u.id,rules:rules(a),until:a.until,reason:a.reason},key);await refresh()});
   }
   if(perm('roles.manage')){const roles=await api('roles');form(panel,'भूमिका|Role',[choice('role','भूमिका|Role',[['','साधारण उपयोगकर्ता|Standard user'],...roles.map(r=>r.code)],u.role_code||''),reason()],async(a,key)=>{await write('set_role',{...a,owner:u.id},key);target=null;await refresh()})}
   const devices=await api('devices',{owner:u.id});for(const d of devices){const acts=perm('users.manage')&&!d.revoked?[button('डिवाइस की पहुँच|Manage device access',()=>{form(panel,null,[reason()],async(a,key)=>{await write('revoke_device',{...a,owner:u.id,id:d.installation},key);await refresh()},'पहुँच वापस लें|Revoke access')})]:[];row(panel,d.label,date(d.last_seen)+' · '+(d.revoked?'Revoked':'Session'),...acts)}
   if(info.activity.length){const activity=P.fold(panel,'हाल की गतिविधि|Recent activity');for(const d of info.activity)row(activity,d.feature,d.day+' · '+d.uses)}
   if(perm('billing.manage'))panel.append(button('सदस्यता और चालान|Subscription & invoices',()=>{target=u;return P.open('billing')}));
   if(perm('finance.read'))panel.append(button('वित्तीय समीक्षा|Financial review',()=>{target=u;return P.open('finance')}));
 }
 section('users','खाते और पहुँच|Users & access',async root=>{
   const fbox=card(root,'खाता खोजें|Find an account');
   form(fbox,null,[optional('q','नाम, मोबाइल, ईमेल|Name, mobile or email','search',filters.q),choice('status','स्थिति|Status',[['','सभी|All'],...statuses],filters.status||''),optional('plan','प्लान कोड|Plan code','text',filters.plan),choice('review','डायरी जाँच|Ledger review',[['','सभी|All'],['pending','जाँच बाकी|Pending'],['reviewed','जाँची हुई|Reviewed'],['empty','खाली|Empty']],filters.review||'')],async a=>{filters=a;offset=0;target=null;await refresh()},'खोजें|Search');
   if(perm('users.manage'))identity(root,'create');
   const users=await api('users',{...filters,offset});empty(root,users);
   for(const u of users)row(root,u.name||u.email||u.id,[u.phone||u.email,u.plan,u.status,u.review].filter(Boolean).join(' · '),button('खोलें|Open',async()=>{target=u;await refresh();document.getElementById('selected-user')?.scrollIntoView()}));
   const paging=P.el('div',undefined,'vk-actions');root.append(paging);
   if(offset)paging.append(button('पिछला|Previous',()=>{offset=Math.max(0,offset-50);return refresh()}));if(users.length===50)paging.append(button('अगला|Next',()=>{offset+=50;return refresh()}));
   if(target){const detail=P.el('div');detail.id='selected-user';root.append(detail);await userDetails(detail,target)}
 },has('users.read'));
 section('roles','भूमिकाएँ|Roles',async root=>{
   const roles=await api('roles');for(const r of roles)row(root,r.code,r.permissions.join(', '));
   form(root,'कस्टम भूमिका|Custom role',[field('role','भूमिका कोड|Role code'),...permissions.map(k=>choice(k,k,[['false','बंद|Off'],['true','अनुमति|Allow']],'false')),reason()],async(a,key)=>{await write('custom_role',{role:a.role,permissions:permissions.filter(k=>a[k]==='true'),reason:a.reason},key);await refresh()});
 },has('roles.manage'));
 section('finance','वित्तीय समीक्षा|Financial review',async root=>{
   const box=card(root,'निजी डायरी की समीक्षा|Private ledger review');
   form(box,null,[field('owner','खाते की ID|Account ID','text',target?.id||''),optional('wedding','शादी की ID (मुख्य डायरी के लिए खाली)|Wedding ID (blank for default)'),reason()],async a=>{
     const scope={owner:a.owner,wedding:a.wedding||a.owner,reason:a.reason};const out=await api('diary_review',scope);
     root.querySelector('.vk-ledger')?.remove();const ledger=card(root,'रिकॉर्ड|Records','vk-card vk-stack vk-ledger');const extras=await api('review_extras',scope);
     if(perm('finance.correct'))form(ledger,'शादी प्रोफ़ाइल में सुधार|Correct wedding profile',[field('name','नाम|Name','text',extras.wedding?.name||''),optional('date','तारीख|Date','date',extras.wedding?.event_date),reason()],async(b,key)=>{await write('correct_wedding',{...scope,...b,expected:extras.wedding},key);await refresh()});
     for(const g of extras.gifts){row(ledger,g.guest,amount(g.amount)+' · '+g.event_date+(g.voided?' · Cancelled':''));
       if(perm('finance.correct')){
         if(!g.voided)form(ledger,'शगुन सुधारें|Correct gift',[field('guest','व्यक्ति|Guest','text',g.guest),field('amount','रकम (₹)|Amount (₹)','money',g.amount/100),optional('item','उपहार|Gift','text',g.item),choice('direction','दिशा|Direction',['received','given'],g.direction),field('date','तारीख|Date','date',g.event_date),reason()],async(b,key)=>{await write('correct_gift',{...scope,...b,id:g.id,expected:g,paise:P.paise(b.amount)},key);await refresh()});
         form(ledger,g.voided?'शगुन बहाल करें|Restore gift':'शगुन रद्द करें|Cancel gift',[reason()],async(b,key)=>{await write(g.voided?'restore_gift':'cancel_gift',{...scope,...b,id:g.id,expected:g},key);await refresh()});
       }}
     if(!out?.payload){text(ledger,label('इस डायरी में कोई लेनदेन नहीं है।|This ledger has no transactions.'));return}
     if(perm('finance.correct')&&scope.wedding===scope.owner)form(ledger,'इस संस्करण को जाँचा हुआ दर्ज करें|Mark this version reviewed',[reason()],async(b,key)=>{await write('mark_review',{owner:scope.owner,stamp:out.stamp,reason:b.reason},key);await refresh()});
     const change=async(op,fields,key)=>{await write(op,{...scope,stamp:out.stamp,...fields},key);await refresh()};
     for(const e of out.payload.entries||[]){row(ledger,e.payee||e.category||e.type,e.date+' · '+amount(Math.round(Number(e.amount)*100))+' · '+(e.note||''));
       if(perm('finance.correct')){const linked=e.type!=='expense'||e.walletPayer||e.loanId||e.settlementOf||e.lastSettlementId||Number(e.pendingAmount)>0||(out.payload.entries||[]).some(t=>t.settlementOf===e.id);
         if(linked)form(ledger,'नोट में सुधार|Correct note',[field('note','नोट|Note','textarea',e.note||''),reason()],async(b,key)=>change('annotate_record',{id:e.id,section:'entries',note:b.note,reason:b.reason},key));
         else{form(ledger,'खर्च में सुधार|Correct expense',[field('amount','रकम (₹)|Amount (₹)','money',e.amount),optional('note','नोट|Note','textarea',e.note),reason()],async(b,key)=>change('correct_entry',{id:e.id,patch:{amount:P.paise(b.amount)/100,note:b.note},reason:b.reason},key));form(ledger,'खर्च रद्द करें|Cancel expense',[reason()],async(b,key)=>change('cancel_entry',{id:e.id,reason:b.reason},key))}}
     }
     for(const l of out.payload.loans||[]){row(ledger,l.bank,amount(Math.round(Number(l.principal)*100)));if(perm('finance.correct'))form(ledger,'लोन नोट में सुधार|Correct loan note',[field('note','नोट|Note','textarea',l.note||''),reason()],async(b,key)=>change('annotate_record',{id:l.id,section:'loans',note:b.note,reason:b.reason},key))}
     for(const id of out.voids||[])if(perm('finance.correct'))form(ledger,label('रद्द खर्च बहाल करें|Restore cancelled expense')+' · '+id,[reason()],async(b,key)=>change('restore_entry',{id,reason:b.reason},key));
   },'कारण दर्ज करके खोलें|Open and log reason');
 },has('finance.read'));
 section('billing','सदस्यता और बिलिंग|Subscriptions & billing',async root=>{
   const plans=await api('plans',{console:true});const ids=plans.map(p=>p.code);
   function planForm(p={}){form(root,p.code?label('प्लान बदलें|Edit plan')+' · '+p.name:'नया प्लान|New plan',[field('code','कोड|Code','text',p.code),field('name','नाम|Name','text',p.name),field('price','मूल्य (₹)|Price (₹)','money',(p.price_paise||0)/100),optional('days','अवधि (दिन, खाली = आजीवन)|Term (days, blank for lifetime)','number',p.days),choice('offered','उपलब्धता|Availability',[['false','छिपा|Unlisted'],['true','उपलब्ध|Offered']],String(p.offered||false)),...ruleFields(p.rules),reason()],async(a,key)=>{await write('save_plan',{code:a.code,name:a.name,price_paise:P.paise(a.price),days:a.days,offered:a.offered==='true',rules:rules(a),reason:a.reason},key);await refresh()})}
   for(const p of plans)planForm(p);planForm();
   form(root,'कूपन|Discount coupon',[field('code','कूपन कोड|Coupon code'),field('amount','छूट (₹)|Discount (₹)','money'),optional('expires_at','समाप्ति|Expires','date'),choice('active','स्थिति|Status',[['true','सक्रिय|Active'],['false','बंद|Disabled']],'true'),reason()],async(a,key)=>{await write('save_coupon',{...a,discount_paise:P.paise(a.amount),active:a.active==='true'},key);await refresh()});
   const ownerField=()=>field('owner','खाते की ID|Account ID','text',target?.id||'');
   form(root,'प्लान सक्रिय करें|Activate plan',[ownerField(),choice('plan','प्लान|Plan',ids,ids[0]),optional('until','कस्टम अंतिम तारीख|Custom expiry','date'),choice('trial','ट्रायल|Trial',[['false','नहीं|No'],['true','हाँ|Yes']],'false'),field('discount','व्यक्तिगत छूट (₹)|User discount (₹)','money','0'),reason()],async(a,key)=>{await write('activate_plan',{...a,trial:a.trial==='true',discount_paise:P.paise(a.discount)},key);await refresh()});
   form(root,'अवधि बढ़ाएँ|Extend subscription',[ownerField(),field('days','अतिरिक्त दिन|Extra days','number'),reason()],async(a,key)=>{await write('extend_plan',a,key);await refresh()});
   form(root,'सदस्यता रद्द करें|Cancel subscription',[ownerField(),reason()],async(a,key)=>{await write('cancel_plan',a,key);await refresh()});
   form(root,'चालान जारी करें|Issue invoice',[ownerField(),choice('plan','प्लान|Plan',ids,ids[0]),optional('coupon','कूपन|Coupon'),optional('due','देय तारीख|Due date','date'),reason()],async(a,key)=>{await write('issue_invoice',{...a,invoice:key},key);await refresh()});
   await P.invoices(root,target?.id);if(target)root.append(button('सभी चालान|All invoices',()=>{target=null;return refresh()}));
 },has('billing.manage'));
 section('config','ऐप सेटिंग|Application settings',async root=>{
   const c=await api('config'),d=c.draft;const preview=card(root,'ड्राफ्ट प्रीव्यू|Draft preview','vk-lead vk-stack');
   const previewName=P.el('h3',d.brand),previewBanner=P.el('p',d.banner);preview.append(previewName,previewBanner);
   const yesNo=[['true','चालू|On'],['false','बंद|Off']];
   const fields=[field('brand','ऐप नाम|App name','text',d.brand),field('accent','मुख्य रंग|Accent colour','color',d.accent),optional('logo','नया लोगो (PNG/JPG/WebP)|New logo (PNG/JPG/WebP)','file'),choice('defaultTheme','डिफ़ॉल्ट थीम|Default theme',['light','dark','system'],d.defaultTheme),choice('registration','नया पंजीकरण|Registration',yesNo,String(d.registration)),choice('maintenance','मेंटेनेंस|Maintenance',yesNo,String(d.maintenance)),optional('banner','डायरी बैनर|Diary banner','textarea',d.banner)];
   for(const [k,t] of [['categories','खर्च श्रेणियाँ|Expense categories'],['paymentMethods','भुगतान माध्यम|Payment methods']])fields.push(optional(k,t+' (one per line)','textarea',(d[k]||[]).join('\n')));
   for(const [k,t] of [['terms','शर्तें|Terms'],['privacy','गोपनीयता|Privacy'],['faq','प्रश्न और उत्तर|FAQ'],['support','सहायता विवरण|Support information']])fields.push(optional(k,t,'textarea',d[k]));
   const homeCards=['shortcuts','totals','wallet','budget','calendar','vendors','expenses','lenders','loans','recent'];
   for(const mod of modules){fields.push(choice('module_'+mod,mod,yesNo,String(d.modules?.[mod]!==false)))}
   const navModules=['overview','borrow','expense','loan','repay'];
   for(const mod of navModules){fields.push(choice('nav_'+mod,mod,yesNo,String(d.navigation?.[mod]!==false)),optional('label_'+mod,mod,'text',d.labels?.[mod]||''))}
   for(const home of homeCards)fields.push(choice('home_'+home,home,yesNo,String(d.dashboard?.[home]!==false)));
   fields.push(choice('loginEnabled','डायरी लॉगिन|Diary login',yesNo,String(d.loginEnabled!==false)),field('backupHours','बैकअप अंतराल (घंटे)|Backup interval (hours)','number',d.backupHours||24),...ruleFields(d.rules),reason());
   const node=form(root,'ड्राफ्ट बदलें|Edit draft',fields,async(a,key)=>{const settings={...d};
     for(const k of ['brand','accent','defaultTheme','banner','terms','privacy','faq','support'])settings[k]=a[k];
     for(const k of ['registration','maintenance'])settings[k]=a[k]==='true';
     for(const k of ['categories','paymentMethods'])settings[k]=a[k].split('\n').map(x=>x.trim()).filter(Boolean);
     settings.modules={...d.modules};settings.navigation={...d.navigation};settings.labels={...d.labels};settings.dashboard={...d.dashboard};
     for(const mod of modules)settings.modules[mod]=a['module_'+mod]==='true';
     for(const mod of navModules){settings.navigation[mod]=a['nav_'+mod]==='true';settings.labels[mod]=a['label_'+mod]}
     for(const home of homeCards)settings.dashboard[home]=a['home_'+home]==='true';
     if(a.logo?.size){if(a.logo.size>90000)throw Error('Logo must be under 90 KB');settings.logo=await new Promise((resolve,reject)=>{const r=new FileReader();r.onload=()=>resolve(r.result);r.onerror=reject;r.readAsDataURL(a.logo)})}
     settings.loginEnabled=a.loginEnabled==='true';settings.backupHours=Number(a.backupHours);settings.rules=rules(a);await write('save_draft',{revision:c.revision,settings,reason:a.reason},key);await refresh();
   },'ड्राफ्ट सेव करें|Save draft');
   function group(title,keys){const labels=keys.map(k=>node.elements[k]?.closest('label')).filter(Boolean);if(!labels.length)return;
     const details=P.el('details',undefined,'vk-form-group'),inner=P.el('div',undefined,'vk-form');labels[0].before(details);details.append(P.el('summary',label(title)),inner);inner.append(...labels);}
   group('होम पर दिखने वाले कार्ड|Home dashboard cards',homeCards.map(k=>'home_'+k));
   group('नेविगेशन और नाम|Navigation & labels',navModules.flatMap(k=>['nav_'+k,'label_'+k]));
   group('पूरे ऐप की सुविधाएँ|Global module availability',modules.map(k=>'module_'+k));
   group('डिफ़ॉल्ट सुविधाएँ और सीमाएँ|Default entitlements & limits',[...modules,'transactions','devices','storage_mb','weddings_limit']);
   group('नीतियाँ और सहायता|Policies & support',['terms','privacy','faq','support']);
   const updateList=(key,name,value,remove,why,req)=>{const map={...d[key]};if(remove)delete map[name];else map[name]=value;return write('save_draft',{revision:c.revision,settings:{...d,[key]:map},reason:why},req).then(refresh)};
   form(root,'सूचना टेम्पलेट बनाएं या बदलें|Add or edit notification template',[field('name','टेम्पलेट नाम|Template name'),optional('body','संदेश|Message','textarea'),choice('mode','काम|Action',[['save','सेव|Save'],['remove','हटाएँ|Remove']],'save'),reason()],async(a,key)=>{if(a.mode==='save'&&!a.body.trim())throw Error(label('संदेश भरें।|Enter a message.'));await updateList('templates',a.name,a.body,a.mode==='remove',a.reason,key)});
   form(root,'कैटेगरी की उपश्रेणियाँ|Category subcategories',[field('name','मुख्य कैटेगरी|Parent category'),optional('items','हर लाइन में एक उपश्रेणी|One subcategory per line','textarea'),reason()],async(a,key)=>{const items=a.items.split('\n').map(v=>v.trim()).filter(Boolean);await updateList('subcategories',a.name,items,!items.length,a.reason,key)});
   for(const [name,v] of Object.entries(d.templates||{}))row(root,name,v);
   for(const [name,v] of Object.entries(d.subcategories||{}))row(root,name,v.join(' · '));
   node.oninput=()=>{previewName.textContent=node.elements.brand.value;previewBanner.textContent=node.elements.banner.value;preview.style.borderInlineStart='8px solid '+node.elements.accent.value};
   form(root,'सेव किया ड्राफ्ट प्रकाशित करें|Publish saved draft',[reason()],async(a,key)=>{await write('publish_config',{...a,revision:c.revision},key);await refresh()});
   const prior=c.versions.filter(v=>v.id!==c.live);if(prior.length)form(root,'पिछले संस्करण पर लौटें|Roll back configuration',[choice('id','संस्करण|Version',prior.map(v=>[String(v.id),'#'+v.id+' · '+date(v.created_at)]),String(prior[0].id)),reason()],async(a,key)=>{await write('rollback_config',{...a,revision:c.revision},key);await refresh()});
 },has('config.edit'));
 section('notices','सूचनाएँ|Notifications',async root=>{
   const templates=P.ctx().settings.templates||{};
   const f=form(root,'सूचना भेजें|Send notification',[choice('audience','किसे भेजें|Audience',[['all','सभी|Everyone'],['plan','प्लान समूह|Plan group'],['user','एक खाता|Individual']],'all'),optional('target','प्राप्तकर्ता ID|Recipient ID'),optional('plan','समूह का प्लान कोड|Group plan code'),choice('kind','प्रकार|Type',['update','promotion','subscription','maintenance'],'update'),field('title','शीर्षक|Title'),field('body','संदेश|Message','textarea'),optional('due_at','भेजने का समय|Schedule for','datetime-local'),reason()],async(a,key)=>{
     if(a.audience==='user'&&!a.target||a.audience==='plan'&&!a.plan)throw Error(label('प्राप्तकर्ता चुनें।|Choose a recipient.'));
     await write('send_notice',{...a,id:key,target:a.audience==='user'?a.target:null,plan:a.audience==='plan'?a.plan:null,due_at:a.due_at?new Date(a.due_at).toISOString():null},key);await refresh();
   },'सूचना दर्ज करें|Queue notification');
   for(const [name,body] of Object.entries(templates))root.append(button(name,()=>{f.parentElement.open=true;f.elements.body.value=body;f.elements.title.value=name;f.elements.body.focus()}));
   const list=card(root,'वितरण इतिहास|Delivery history'),items=await api('notice_history');empty(list,items);for(const m of items)row(list,m.title,[m.audience,date(m.due_at),label('पढ़े गए|Read')+' '+m.read_count].join(' · '));
 },has('notify.send'));
 section('tickets','सहायता डेस्क|Support desk',P.tickets,has('support.manage'));
 section('usage','सुविधा उपयोग|Feature usage',async root=>{const items=await api('usage');empty(root,items);for(const a of items)row(root,a.feature,a.uses+' '+label('बार|visits')+' · '+a.users+' '+label('खाते|accounts'))},has('reports.read'));
 section('health','सिस्टम जाँच|System health',async root=>{
   const t=performance.now(),h=await api('health');const box=card(root,'डेटाबेस और स्टोरेज|Database & storage');row(box,'API',Math.round(performance.now()-t)+' ms · '+date(h.checked_at));row(box,'PostgreSQL',h.db+' · '+(h.db_bytes/1048576).toFixed(1)+' MB');row(box,label('डायरी सुरक्षा|Diary row security'),String(h.protected_diaries));row(box,label('निजी बिल स्टोरेज|Private receipt storage'),String(h.private_bills)+' · '+(h.storage_bytes/1048576).toFixed(2)+' MB');row(box,label('अंतिम बैकअप|Latest snapshot'),date(h.last_snapshot)+' · '+h.snapshots);
   for(const j of h.jobs)row(box,j.job,j.error||date(j.last_success));if(h.issues)for(const issue of h.issues)row(box,issue.label,String(issue.value));
   const d=await api('doctor');const diag=card(root,'ERP Doctor');
   row(diag,label('बैकअप चेकसम|Backup checksums'),d.snapshot_samples+' · '+label('त्रुटियाँ|Errors')+' '+d.invalid_snapshots);
   row(diag,label('चालान मिलान त्रुटियाँ|Invoice balance exceptions'),String(d.unbalanced_invoices_sample));
   row(diag,label('बैकअप शेड्यूलर|Backup scheduler'),d.scheduler.available?'pg_cron':'Unavailable');
   for(const e of d.errors)row(diag,e.screen+' · '+e.kind,String(e.hits)+' · '+date(e.last_seen));
   if(perm('health.repair'))form(diag,'बैकअप कार्य फिर चलाएँ|Retry backup job',[reason()],async(a,key)=>{await write('doctor',{repair:'snapshots',reason:a.reason},key);await refresh()});
   root.append(button('फिर जाँचें|Check again',refresh));
 },has('health.read'));
 section('security','लॉगिन और सुरक्षा|Login & security',async root=>{
   const r=await api('security_report');const box=card(root,'पिछले 24 घंटे|Last 24 hours');row(box,label('असफल लॉगिन|Failed sign-ins'),String(r.failed_24h));row(box,label('रद्द सत्र|Revoked sessions'),String(r.revoked_24h));
   for(const j of r.identity_jobs)row(root,j.operation+' · '+j.id,'Identity reconciliation · '+date(j.created_at));
   for(const e of r.events)row(root,e.success?label('लॉगिन सफल|Successful login'):label('लॉगिन असफल|Failed login'),[e.channel,e.owner,date(e.at)].filter(Boolean).join(' · '));
 },has('audit.read'));
 section('audit','बदलाव का इतिहास|Audit history',async root=>{
   let cursor=0;const more=button('और देखें|More',load);root.append(more);async function load(){const items=await api('audit',{offset:cursor});if(!cursor)empty(root,items);for(const r of items){const d=P.fold(root,r.action+' · '+date(r.at));text(d,r.reason);text(d,[r.actor,r.subject].filter(Boolean).join(' → '));d.append(P.el('pre',json({before:r.before_value,after:r.after_value})))}cursor+=items.length;more.hidden=items.length<50}await load();
 },has('audit.read'));
 P.begin();
})();