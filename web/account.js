'use strict';
(()=>{
 const P=Portal,{V,label,section,card,text,row,button,form,field,api,write,refresh,empty,amount,date,today}=P;
 const user=()=>P.ctx().user, wedding=()=>V.activeWedding(user()), optional=(k,t,type='text',v='')=>field(k,t,type,v,null,false);
 section('weddings','शादी की डायरी|Wedding diaries',async root=>{
   const profiles=await api('weddings');const current=profiles.find(x=>x.id===wedding())||profiles[0];V.wedding(user(),current.id);
   const lead=card(root,'','vk-lead vk-stack');lead.append(P.el('h3',current.name));text(lead,[current.date,P.ctx().settings.banner].filter(Boolean).join(' · '));
   const list=card(root,'मेरी डायरियाँ|My diaries');
   for(const w of profiles){row(list,w.name,w.date||'',button('हिसाब खोलें|Open ledger',()=>{V.wedding(user(),w.id);location.assign('index.html')}));
     if(P.allowed('weddings'))form(list,label('नाम / तारीख बदलें|Edit name or date')+' · '+w.name,[field('name','शादी का नाम|Wedding name','text',w.name),optional('date','शादी की तारीख|Wedding date','date',w.date)],async(a,key)=>{await write('save_wedding',{...a,id:w.id},key);await refresh()})}
   if(P.allowed('weddings'))form(root,'शादी जोड़ें|Add wedding',[field('name','शादी का नाम|Wedding name'),optional('date','शादी की तारीख|Wedding date','date')],async(a,key)=>{await write('save_wedding',{...a,id:key},key);await refresh()});
 });
 section('shagun','शगुन और उपहार|Shagun & gifts',async root=>{
   const w=wedding(), list=card(root,'शगुन रजिस्टर|Gift register');let offset=0;
   const choices=[['received','मिला|Received'],['given','दिया|Given']];
   form(root,'शगुन दर्ज करें|Record a gift',[field('guest','व्यक्ति का नाम|Guest name'),field('direction','लेनदेन|Direction','','received',choices),field('amount','रकम (₹)|Amount (₹)','money','0'),optional('item','उपहार का विवरण|Gift description'),field('date','तारीख|Date','date',today())],async(a,key)=>{await write('add_gift',{id:key,wedding:w,guest:a.guest,direction:a.direction,paise:P.paise(a.amount),item:a.item,date:a.date},key);await refresh()});
   const more=button('और देखें|Load more',load);root.append(more);
   async function load(){const gifts=await api('gifts',{wedding:w,offset});if(offset===0)empty(list,gifts);for(const g of gifts)row(list,g.guest+' · '+amount(g.amount),[label(g.direction==='given'?'दिया|Given':'मिला|Received'),g.event_date,g.item].filter(Boolean).join(' · '));offset+=gifts.length;more.hidden=gifts.length<100}
   await load();api('track',{feature:'shagun'}).catch(()=>{});
 },()=>P.allowed('shagun'));
 section('vendors','दुकानदार और भुगतान|Vendors & payments',async root=>{
   const w=wedding(),items=await api('vendors',{wedding:w});
   const fields=v=>[field('name','दुकानदार का नाम|Vendor name','text',v.name||''),optional('phone','मोबाइल|Mobile','tel',v.phone||''),optional('notes','नोट|Notes','textarea',v.notes||'')];
   const save=v=>async(a,key)=>{await write('save_vendor',{...a,id:v.id||key,wedding:w},key);await refresh()};
   form(root,'दुकानदार जोड़ें|Add vendor',fields({}),save({}));empty(root,items);
   for(const v of items){const box=card(root,v.name);row(box,label('चुकाया|Paid'),amount(Math.round(v.paid*100)));row(box,label('बाकी|Outstanding'),amount(Math.round(v.due*100)));if(v.phone||v.notes)text(box,[v.phone,v.notes].filter(Boolean).join(' · '));
     const f=form(box,'संपर्क बदलें|Edit contact',fields(v),save(v));f.elements.name.readOnly=true;}
 },()=>P.allowed('expense'));
 section('documents','दस्तावेज़|Documents',async root=>{
   const w=wedding();const info=card(root,'PDF दस्तावेज़|PDF documents');text(info,label('इस शादी के अनुबंध, कोटेशन और PDF बिल (10 MB तक)।|Wedding contracts, quotations and PDF receipts, up to 10 MB each.'));
   form(info,null,[field('title','दस्तावेज़ का नाम|Document title'),field('file','PDF चुनें|Choose PDF','pdf')],async(a,key)=>{
     const file=a.file;if(!file.size||file.size>10485760||!(await file.slice(0,5).text()).startsWith('%PDF-'))throw Error(label('सही PDF चुनें (अधिकतम 10 MB)।|Choose a PDF up to 10 MB.'));
     const name=user()+'/'+w+'/'+key+'.pdf';await V.blob('/storage/v1/object/vivah-wedding-documents/'+name,file);
     await write('attach_document',{wedding:w,id:key,title:a.title},key);await refresh();
   },'दस्तावेज़ सेव करें|Save document');
   let offset=0;const more=button('और देखें|Load more',load);root.append(more);
   async function load(){const docs=await api('documents',{wedding:w,offset});if(!offset)empty(root,docs);
     for(const d of docs)row(root,d.title,date(d.created_at),button('PDF डाउनलोड करें|Download PDF',async()=>{
       const content=await V.blob('/storage/v1/object/vivah-wedding-documents/'+d.object_name);
       if(window.DiaryAndroid){const reader=new FileReader();reader.onload=()=>DiaryAndroid.savePdf(String(reader.result).split(',')[1]);reader.readAsDataURL(content);return}
       const a=P.el('a'),url=URL.createObjectURL(content);a.href=url;a.download=d.title+'.pdf';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
     }));offset+=docs.length;more.hidden=docs.length<100}
   await load();
 },()=>P.allowed('attachments'));
 section('billing','प्लान और बिल|Plans & invoices',async root=>{
   const [s,plans]=await Promise.all([api('subscription'),api('plans')]);const box=card(root,'मेरा प्लान|My plan');row(box,s.effective,s.valid_until?label('वैधता|Valid until')+' '+date(s.valid_until):'');
   for(const p of plans)row(box,p.name,amount(p.price_paise)+(p.days?' · '+p.days+' '+label('दिन|days'):''));
   await P.invoices(root);api('track',{feature:'billing'}).catch(()=>{});
 },()=>P.allowed('billing'));
 section('inbox','संदेश|Inbox',async root=>{const items=await api('messages');empty(root,items);
   for(const m of items){const actions=m.read_at?[]:[button('पढ़ा हुआ चिह्नित करें|Mark as read',async()=>{await write('mark_read',{id:m.id});await refresh()})];row(root,m.title,m.body+'\n'+date(m.due_at),...actions)}
 });
 section('support','सहायता|Support',P.tickets);
 section('backup','बैकअप और बहाली|Backups & recovery',async root=>{
   const w=wedding();const data=await api('snapshots',{wedding:w});const box=card(root,'डायरी के संस्करण|Diary versions');
   text(box,label('बहाली से इस शादी की डायरी चयनित समय पर लौटेगी।|Restoring replaces this wedding ledger with the selected version.'));
   box.append(button('अभी बैकअप बनाएँ|Back up now',async()=>{await write('backup_now',{wedding:w});await refresh()},'primary'));empty(box,data.items);
   for(const s of data.items){row(box,date(s.created_at),s.source,button('बहाल करें|Restore',async()=>{if(!confirm(label('इस समय का हिसाब बहाल करें?|Restore the ledger to this version?')))return;await write('restore_snapshot',{wedding:w,id:s.id,stamp:data.stamp});await refresh()}))}
   if(P.allowed('exports'))box.append(button('मेरे खाते का डेटा डाउनलोड करें|Download my account data',async()=>{const data=await api('owner_export');const payload=JSON.stringify(data,null,2);
     if(window.DiaryAndroid){DiaryAndroid.saveDocument('shaadi-account.json','application/json',payload);return}
     const url=URL.createObjectURL(new Blob([payload],{type:'application/json'}));const a=P.el('a');a.href=url;a.download='shaadi-account.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
   }));
 },()=>P.allowed('backup'));
 section('settings','पसंद और सुरक्षा|Preferences & security',async root=>{
   const settings=P.ctx().settings;const box=card(root,'दिखावट और भाषा|Appearance & language');
   form(box,null,[field('language','भाषा|Language','',V.lang(),[['hi','हिन्दी'],['en','English']]),field('theme','रंग योजना|Theme','',localStorage.getItem('vivah.theme')||settings.defaultTheme,[['system','डिवाइस के अनुसार|System'],['light','हल्की|Light'],['dark','गहरी|Dark']])],async a=>{localStorage.setItem('vivah.language',a.language);localStorage.setItem('vivah.theme',a.theme);location.reload()});
   const devices=card(root,'लॉगिन डिवाइस|Signed-in devices');const items=await api('devices',{owner:user()});for(const d of items)row(devices,d.label,date(d.last_seen),button('पहुँच वापस लें|Revoke access',async()=>{if(!confirm(label('इस डिवाइस की पहुँच वापस लें?|Revoke this device?')))return;await write('revoke_device',{owner:user(),id:d.installation,reason:'Account owner revoked device'});if(d.installation===localStorage.getItem('vivah.installation')){sessionStorage.removeItem(V.sessionKey);location.assign('index.html')}else await refresh()}));
   for(const [key,t] of [['terms','शर्तें|Terms'],['privacy','गोपनीयता|Privacy'],['faq','सामान्य प्रश्न|FAQ'],['support','संपर्क|Support contact']])if(settings[key])text(card(root,t),settings[key]);
   if(P.ctx().staff)root.append(button('एडमिन पैनल|Admin panel',()=>V.protectedLink('admin')));
 });
 P.begin();
})();