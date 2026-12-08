function validDiary(data) {
  const id = value => typeof value === 'string' && /^[a-z0-9_-]{1,80}$/i.test(value);
  const date = value => {
    if(typeof value!=='string' || !/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
    const time=Date.parse(value+'T12:00:00Z');
    return Number.isFinite(time) && new Date(time).toISOString().slice(0,10)===value;
  };
  const optionalDate = value => value==null || value==='' || date(value);
  const money = value => ['number','string'].includes(typeof value) && value !== '' && Number.isFinite(Number(value)) && Number(value) >= 0;
  const fields = (row, names) => names.every(name => row[name] == null || typeof row[name] === 'string');
  const rows = (list, check) => Array.isArray(list) && list.every(row => row && id(row.id) && check(row)) &&
    new Set(list.map(row => row.id)).size === list.length;
  const name = v => typeof v==='string' && v.trim().length>0 && v.length<=80;
  const cents = v => Number.isSafeInteger(v) && v>=0;
  return !!data && (data.walletMoves==null || rows(data.walletMoves,m=>date(m.date) && name(m.name) && (m.kind==='set' ? cents(m.target)&&Number.isSafeInteger(m.delta) : m.kind==='transfer'&&name(m.to)&&m.to!==m.name&&cents(m.paisa)&&m.paisa>0))) && (data.budget == null || money(data.budget)) &&
    rows(data.people, p => typeof p.name === 'string' && optionalDate(p.dueDate) && fields(p,['phone','note'])) &&
    rows(data.entries, e => ['borrow','expense','repay'].includes(e.type) && date(e.date) && money(e.amount) &&
      (e.personId == null || id(e.personId)) && (e.loanId == null || id(e.loanId)) &&
      (e.settlementOf == null || id(e.settlementOf)) && optionalDate(e.vendorDue) && optionalDate(e.installmentDue) && optionalDate(e.followingDue) &&
      (e.pendingAmount == null || money(e.pendingAmount)) && (e.interestRate == null || money(e.interestRate)) &&
      fields(e,['walletPayer','category','note','payee','method','repayType'])) &&
    (data.loans == null || rows(data.loans, l => date(l.start) && date(l.firstDue) && money(l.principal) && money(l.emi) &&
      (l.nextDue == null || date(l.nextDue)) && (l.scheduleAnchor == null || date(l.scheduleAnchor)) &&
      ['paidCount','paidPrincipal','rate','tenure'].every(key=>l[key]==null || l[key]==='' || money(l[key])) &&
      fields(l,['bank','purpose','account','note','remindedFor'])));
}

(() => {
  const cfg = window.DIARY_CLOUD;
  let offerInstall = () => {};
  if(cfg?.apkDownload && !window.DiaryAndroid){
    const dialog=$('apkDialog');
    const open=()=>{
      if(!dialog.open) dialog.showModal();
      try { sessionStorage.setItem('shaadiDiaryApkPrompt','shown'); } catch {}
    };
    document.querySelectorAll('[data-open-apk]').forEach(button=>{
      button.hidden=false;
      button.onclick=open;
    });
    dialog.querySelector('[download]').addEventListener('click',()=>dialog.close());
    offerInstall=()=>{
      try { if(!sessionStorage.getItem('shaadiDiaryApkPrompt')) open(); } catch {}
    };
  }
  const status = document.getElementById('cloudStatus');
  const actions = document.getElementById('cloudActions');
  const gate = $('accountGate');
  const form = $('accountForm');
  const password = $('accountPassword');
  const feedback = $('accountStatus');
  const submit = $('accountSubmit');
  const refreshButton = $('diaryRefresh');
  const refreshStatus = $('diaryRefreshStatus');
  const sessionKey = 'shaadiDiarySession_v1';
  let signup = false;
  let email = false;
  if (!window.Vivah.ready) {
    feedback.textContent = 'लॉग इन सेवा अभी उपलब्ध नहीं है।';
    submit.disabled = true;
    return;
  }
  const base = cfg.url.replace(/\/$/, '');
  let session;
  let busy = false;
  let syncTimer;
  let ancestor = null;
  const emptyDiary = () => ({people:[],entries:[],loans:[],budget:0});
  const normalized = data => ({...emptyDiary(),...data,loans:data?.loans||[],budget:Number(data?.budget||0)});

  function show(message) {
    gate.hidden = !!session;
    document.body.classList.toggle('diary-locked',!session);
    actions.hidden = !session;
    status.textContent = session ? (message || 'साइन इन है। आपका हिसाब अपने-आप क्लाउड से सिंक होगा।') : '';
    feedback.textContent = !session ? (message || '') : '';
  }

  function setMode(create, useEmail) {
    signup = create;
    email = useEmail;
    for (const [field,visible] of [['Name',signup],['Phone',!email],['Email',email]]) {
      $('account'+field+'Row').hidden = !visible;
      $('account'+field).required = visible;
      $('account'+field).disabled = !visible;
    }
    $('confirmPasswordRow').hidden = !signup;
    $('confirmPassword').disabled = !signup;
    $('confirmPassword').required = signup;
    $('passwordHint').hidden = !signup;
    password.minLength = signup ? 8 : 0;
    password.autocomplete = signup ? 'new-password' : 'current-password';
    if(signup) password.setAttribute('aria-describedby','passwordHint');
    else password.removeAttribute('aria-describedby');
    for(const [id,active] of [['accountLogin',!signup],['accountToggle',signup],['accountPhoneToggle',!email],['accountEmailToggle',email]]) {
      $(id).setAttribute('aria-pressed',String(active));
    }
    $('accountTitle').textContent = signup ? 'अपनी डायरी बनाएँ' : 'अपनी डायरी खोलें';
    submit.textContent = signup ? 'अकाउंट बनाएँ' : 'लॉग इन करें';
    show();
  }

  function revealPassword(visible) {
    password.type=$('confirmPassword').type=visible?'text':'password';
    const button=$('passwordReveal');
    button.setAttribute('aria-pressed',String(visible));
    button.setAttribute('aria-label',visible?'पासवर्ड छिपाएँ':'पासवर्ड दिखाएँ');
    button.textContent=visible?'छिपाएँ':'दिखाएँ';
  }

  function readDiary(key) {
    try {
      const data=JSON.parse(localStorage.getItem(key)||'null');
      if(validDiary(data)) return {people:[],entries:[],loans:[],budget:0,...data};
    } catch {}
    return null;
  }


  let adminGeneration=0;
  let adminPage=0;
  const adminOutput=$('adminOutput');
  function clearAdmin(){
    adminGeneration++;
    adminPage=0;
    $('adminOpen').hidden=true;
    $('adminTerm').value='';
    $('adminFilter').value='list';
    adminOutput.replaceChildren();
  }
  function adminRpc(action,fields={}){
    return request('/rest/v1/rpc/vivah_console',{method:'POST',payload:{action,...fields}});
  }
  function element(tag,text){
    const node=document.createElement(tag);
    node.textContent=text;
    return node;
  }
  function adminButton(label,click){
    const button=element('button',label);
    button.type='button';button.className='budget-btn';button.onclick=click;
    return button;
  }
  const adminFields={name:'नाम',phone:'मोबाइल',dueDate:'वापसी की तारीख',amount:'रकम',category:'श्रेणी',date:'तारीख',note:'नोट',interestRate:'मासिक ब्याज दर',payee:'दुकानदार',pendingAmount:'बाकी रकम',vendorDue:'बिल की तारीख',bank:'बैंक',purpose:'उद्देश्य',principal:'मूलधन',emi:'किस्त',nextDue:'अगली किस्त',method:'तरीका',type:'प्रकार',personId:'ग्राहक',loanId:'लोन'};
  async function adminLoad(account){
    const generation=++adminGeneration;
    adminOutput.textContent='लोड हो रहा है…';
    try{
      const [data,overview]=await Promise.all([adminRpc(account?'detail':$('adminFilter').value,account?{target:account.id}:{term:$('adminTerm').value.trim(),page_no:adminPage}),account?null:adminRpc('overview')]);
      if(generation!==adminGeneration)return;
      adminOutput.replaceChildren();
      if(account){
        adminOutput.append(adminButton('‹ खातों पर लौटें',()=>adminLoad()),element('h3',account.name||account.contact));
        if(!data?.payload){adminOutput.append(element('p','इस खाते में अभी कोई सिंक हुई डायरी नहीं है।'));return;}
        const d=data.payload;
        adminOutput.append(element('p','बजट '+fmt(d.budget||0)+' · अंतिम सिंक '+new Date(data.saved_at).toLocaleString('hi-IN')));
        for(const [label,rows] of [['ग्राहक',d.people],['लेन-देन',d.entries],['लोन और EMI',d.loans]]){
          const group=document.createElement('details');
          group.append(element('summary',label+' ('+(rows||[]).length+')'));
          for(const row of rows||[]){
            const info=element('p',Object.entries(row).filter(([k,v])=>k!=='id'&&v!=null&&v!=='').map(([k,v])=>{
              if(k==='personId')v=d.people.find(p=>p.id===v)?.name||v;
              if(k==='loanId')v=d.loans?.find(l=>l.id===v)?.bank||v;
              return (adminFields[k]||k)+' · '+String(v);
            }).join('\n'));
            info.className='admin-fields';group.append(info);
          }
          adminOutput.append(group);
        }
        adminOutput.append(adminButton('यह हिसाब जाँचा हुआ दर्ज करें',async()=>{
          try{await adminRpc('review',{target:account.id,stamp:data.saved_at});if(generation===adminGeneration)adminLoad();}
          catch{if(generation===adminGeneration)adminOutput.append(element('p','हिसाब फिर खोलकर जाँचें।'));}
        }));
      }else{
        const counts=document.createElement('div');counts.className='vh-metrics';
        for(const [label,value] of [['कुल खाते',overview.accounts],['सिंक हुई डायरी',overview.synced],['जाँच बाकी',overview.pending],['अभी सिंक नहीं हुई',overview.empty]]){
          const item=document.createElement('div');item.append(element('small',label),element('b',value));counts.append(item);
        }
        adminOutput.append(counts);
        if(!data.length)adminOutput.append(element('p','कोई खाता नहीं मिला।'));
        for(const row of data.slice(0,25)){
          const line=document.createElement('div');line.className='admin-line';
          const name=element('strong',row.name||'खाता');name.append(element('small',row.contact||''),element('small',row.reviewed?'जाँचा हुआ':row.saved_at?'जाँच बाकी':'डायरी खाली'));
          line.append(name,adminButton('हिसाब देखें',()=>adminLoad(row)));adminOutput.append(line);
        }
        if(adminPage)adminOutput.append(adminButton('पिछले खाते',()=>{adminPage--;adminLoad();}));
        if(data.length>25)adminOutput.append(adminButton('अगले खाते',()=>{adminPage++;adminLoad();}));
      }
    }catch{if(generation===adminGeneration)adminOutput.textContent='एडमिन डेटा नहीं खुला। अनुमति और कनेक्शन जाँचें।';}
  }
  $('adminOpen').onclick=()=>Vivah.protectedLink('admin');
  $('adminFilter').onchange=()=>{adminPage=0;adminLoad();};
  $('adminSearch').onsubmit=event=>{event.preventDefault();adminPage=0;adminLoad();};

  let weddingId;
  function endpoint(){return weddingId===session.user.id?'/rest/v1/diary_backups':'/rest/v1/vk_wedding_diaries';}
  function scope(){return 'user_id=eq.'+encodeURIComponent(session.user.id)+(weddingId===session.user.id?'':'&wedding_id=eq.'+encodeURIComponent(weddingId));}
  async function start(account) {
    if (!account?.access_token || !account.user?.id) throw new Error('लॉग इन पूरा नहीं हुआ।');
    let ctx;
    try { ctx=await Vivah.connect(account); }
    catch(error){end();throw error;}
    weddingId=Vivah.activeWedding(account.user.id);
    if(weddingId!==account.user.id){
      const profiles=await Vivah.rpc('weddings',{},account);
      if(!profiles.some(p=>p.id===weddingId))weddingId=account.user.id;
    }
    session=account;window.vkContext=ctx;
    clearAdmin();$('adminOpen').hidden=!ctx.staff;
    Vivah.saveSession(account);Vivah.apply(ctx.settings);window.applyDiarySettings(ctx);
    const next=sessionStorage.getItem('vivah.return');
    if(['admin','account'].includes(next)){sessionStorage.removeItem('vivah.return');Vivah.protectedLink(next);return;}
    KEY=LEGACY_KEY+':'+account.user.id+(weddingId===account.user.id?'':':wedding:'+weddingId);
    const local = readDiary(KEY);
    ancestor = local ? readDiary(KEY+':synced') : null;
    db = local || emptyDiary();
    const name=String(account.user.user_metadata?.full_name || '').trim();
    $('diaryGreeting').textContent=name ? name+' की डायरी' : 'शादी का हर हिसाब, एक जगह।';
    render();
    go('overview');
    checkEmiReminders();
    scheduleSync(0);
  }

  function end() {
    if($('billDialog')?.open)$('billDialog').close();
    clearAdmin();
    window.vkContext=null;
    session = undefined;
    KEY = LEGACY_KEY;
    clearTimeout(syncTimer);
    ancestor = null;
    refreshStatus.textContent='';
    try { sessionStorage.removeItem(sessionKey); } catch {}
    db = {people:[],entries:[],loans:[],budget:0};
    closeAppModal();
    closeCustomerModal();
    resetDiaryForms();
    form.reset();
    revealPassword(false);
    render();
    setMode(false,false);
  }

  function scheduleSync(delay=650, manual=false) {
    clearTimeout(syncTimer);
    if(!session) return;
    if(manual) refreshStatus.textContent='ताज़ा कर रहे हैं…';
    syncTimer=setTimeout(()=>{
      if(busy || document.querySelector('.modal-backdrop.open')){
        scheduleSync(1500,manual);
        return;
      }
      run(async()=>{
        try {
          const result=await syncDiary();
          refreshStatus.textContent='सिंक '+new Date().toLocaleTimeString('hi-IN',{hour:'2-digit',minute:'2-digit'});
          if(manual)showToast('हिसाब रिफ्रेश हो गया।');
          return result;
        } catch(error) {
          if(session) refreshStatus.textContent='सिंक बाकी है';
          if(manual)showToast(error instanceof TypeError?'कनेक्शन जाँचें और फिर रिफ्रेश करें।':error.message);
          throw error;
        }
      });
    },delay);
  }

  // A saved common snapshot lets each device distinguish edits from deletions.
  function mergeDiary(local,remote,previous) {
    function equal(a,b) {
      if(a===b)return true;
      if(!a||!b||typeof a!=='object'||typeof b!=='object')return false;
      const keys=Object.keys(a);
      return keys.length===Object.keys(b).length&&keys.every(key=>Object.prototype.hasOwnProperty.call(b,key)&&equal(a[key],b[key]));
    }
    function pick(localValue,remoteValue,baseValue) {
      if(equal(localValue,remoteValue)||equal(remoteValue,baseValue))return localValue;
      if(equal(localValue,baseValue))return remoteValue;
      throw new Error('एक ही रिकॉर्ड दोनों डिवाइस पर बदला है। इस डिवाइस का हिसाब सुरक्षित है।');
    }
    const merged=emptyDiary();
    for(const field of ['people','entries','loans']){
      const a=new Map(local[field].map(row=>[row.id,row]));
      const b=new Map(remote[field].map(row=>[row.id,row]));
      const c=new Map(previous[field].map(row=>[row.id,row]));
      merged[field]=[...new Set([...a.keys(),...b.keys(),...c.keys()])].sort()
        .map(id=>pick(a.get(id),b.get(id),c.get(id))).filter(Boolean);
    }
    for(const key of new Set([...Object.keys(local),...Object.keys(remote),...Object.keys(previous)])){
      if(['people','entries','loans','walletMoves','budget'].includes(key))continue;
      const value=pick(local[key],remote[key],previous[key]);if(value!==undefined)merged[key]=value;
    }
    const moves=pick(local.walletMoves||[],remote.walletMoves||[],previous.walletMoves||[]);
    if(moves.length)merged.walletMoves=moves;
    merged.budget=pick(Number(local.budget),Number(remote.budget),Number(previous.budget));
    return {merged,changed:!equal(merged,remote)};
  }

  function remember(snapshot) {
    localStorage.setItem(KEY+':synced',JSON.stringify(snapshot));
    ancestor=snapshot;
  }

  async function syncDiary() {
    let ctx;
    try{ctx=await Vivah.rpc('context');}
    catch(error){if(error.status===401||error.status===403)end();throw error;}
    if(!session||session.user.id!==ctx.user)return;
    if(JSON.stringify(window.vkContext)!==JSON.stringify(ctx)){window.vkContext=ctx;Vivah.apply(ctx.settings);window.applyDiarySettings(ctx);$('adminOpen').hidden=!ctx.staff;}
    const resource=endpoint();
    const userId=session.user.id;
    for(let attempt=0;attempt<3;attempt++){
      const [row]=await request(resource+'?select=payload,saved_at&'+scope()+'&limit=1');
      if(row&&!validDiary(row.payload))throw new Error('क्लाउड डेटा पढ़ा नहीं जा सका। इस डिवाइस का हिसाब सुरक्षित है।');
      const remote=normalized(row?.payload);
      const original=JSON.parse(JSON.stringify(normalized(db)));
      const {merged,changed}=mergeDiary(original,remote,ancestor||emptyDiary());
      if(changed){
        const savedAt=new Date(Math.max(Date.now(),row?Date.parse(row.saved_at)+1:0)).toISOString();
        const payload={payload:merged,saved_at:savedAt};
        const updated=await request(row
          ? resource+'?'+scope()+'&saved_at=eq.'+encodeURIComponent(row.saved_at)
          : resource+'?on_conflict='+(weddingId===userId?'user_id':'wedding_id'),{
          method:row?'PATCH':'POST',
          payload:row?payload:{user_id:userId,...(weddingId===userId?{}:{wedding_id:weddingId}),...payload},
          prefer:row?'return=representation':'resolution=ignore-duplicates,return=representation'
        });
        if(!updated?.length)continue;
      }
      const current=mergeDiary(normalized(db),merged,original).merged;
      if(JSON.stringify(current)!==JSON.stringify(db)){
        localStorage.setItem(KEY,JSON.stringify(current));
        db=current;
        render();
      }
      remember(merged);
      if(JSON.stringify(current)!==JSON.stringify(merged))scheduleSync();
      return 'क्लाउड सिंक पूरा हुआ।';
    }
    throw new Error('क्लाउड पर हिसाब अभी बदल रहा है। थोड़ी देर में फिर सिंक होगा।');
  }

  function mobile(raw) {
    const value=raw.trim().replace(/[०-९]/g,c=>String(c.charCodeAt(0)-0x966)).replace(/[ ()-]/g,'');
    if (/^[6-9][0-9]{9}$/.test(value)) return '+91'+value;
    if (/^91[6-9][0-9]{9}$/.test(value)) return '+'+value;
    if (/^\+[1-9][0-9]{7,14}$/.test(value)) return value;
    throw new Error('सही मोबाइल नंबर लिखें। दूसरे देश के लिए + और देश का कोड लगाएँ।');
  }
  const mobileAliasDomain='mobile.shaadi-kharch-diary-three.vercel.app';

  async function request(path, { method = 'GET', payload, prefer, imageFile, asBlob = false } = {}) {
    if((path.startsWith('/rest/') || path.startsWith('/storage/')) && session?.refresh_token && Number(session.expires_at)*1000 < Date.now()+30000){
      const refreshed=await request('/auth/v1/token?grant_type=refresh_token',{
        method:'POST',payload:{refresh_token:session.refresh_token}
      });
      session=refreshed;
      try { sessionStorage.setItem(sessionKey,JSON.stringify(refreshed)); } catch {}
    }
    const headers = { apikey: cfg.publishableKey };
    if (session) headers.Authorization = 'Bearer ' + session.access_token;
    if (payload) headers['Content-Type'] = 'application/json';
    if (imageFile) headers['Content-Type'] = imageFile.type;
    if (prefer) headers.Prefer = prefer;
    const response = await fetch(base + path, { method, headers, cache:'no-store', body: imageFile || (payload ? JSON.stringify(payload) : undefined) });
    if (!response.ok) {
      if (response.status === 401 && session) {
        end();
        throw new Error('सत्र समाप्त हो गया। फिर से साइन इन करें।');
      }
      const error=await response.json().catch(()=>({}));
      const code=error.error_code || error.code;
      if(code==='42501' && session){try{await Vivah.rpc('context');}catch(check){if(check.status===401||check.status===403)end();}throw Error(Vivah.tr('इस खाते को यह काम करने की अनुमति नहीं है।','This account cannot perform that action.'));}
      if(code==='P0001' && error.message)throw Error(error.message);
      const messages={
        invalid_credentials:'मोबाइल नंबर या ईमेल और पासवर्ड जाँचें।',
        email_not_confirmed:'यह पुराना अकाउंट सक्रिय नहीं है।',
        email_exists:'इस ईमेल से अकाउंट पहले से है। लॉग इन करें।',
        user_already_exists:'इस जानकारी से अकाउंट पहले से है। लॉग इन करें।',
        weak_password:'नया, मजबूत पासवर्ड चुनें।',
        over_request_rate_limit:'बहुत ज़्यादा कोशिशें हुई हैं। थोड़ी देर बाद दोबारा कोशिश करें।',
        temporarily_unavailable:'लॉग इन सेवा अभी उपलब्ध नहीं है। थोड़ी देर बाद फिर कोशिश करें।',
        origin_not_allowed:'इस ऐप से लॉग इन की अनुमति नहीं है।',
        method_not_allowed:'लॉग इन अनुरोध सही नहीं है।'
      };
      throw new Error(messages[code] || (path.startsWith('/auth/') ? 'अनुरोध पूरा नहीं हुआ। अपनी जानकारी जाँचकर फिर कोशिश करें।' : 'क्लाउड अनुरोध पूरा नहीं हुआ। दोबारा कोशिश करें।'));
    }
    return asBlob ? response.blob() : response.status === 204 ? null : response.json();
  }

  function billPath(owner,name){
    if(!owner || owner!==session?.user?.id || !/^[a-z0-9-]+\.(jpg|png|webp)$/i.test(name))
      throw new Error('बिल खोलने के लिए उसी खाते में लॉग इन करें।');
    return '/storage/v1/object/vivah-expense-bills/'+encodeURIComponent(owner)+'/'+name;
  }

  const billTypes={'image/jpeg':'jpg','image/png':'png','image/webp':'webp'};
  window.uploadExpenseBill=async file=>{
    if(!billTypes[file.type] || file.size===0 || file.size>10485760)
      throw new Error('JPG, PNG या WebP फोटो चुनें (अधिकतम 10 MB)।');
    const owner=session?.user?.id;
    const name=newId()+'.'+billTypes[file.type];
    await request(billPath(owner,name),{method:'POST',imageFile:file});
    if(session?.user?.id!==owner)throw new Error('खाता बदल गया है। फिर से कोशिश करें।');
    return name;
  };

  let billRequest=0;
  window.viewExpenseBill=async (id,index=0)=>{
    const entry=db.entries.find(row=>row.id===id);
    const names=typeof billPhotos==='function'?billPhotos(entry):[entry?.billImage];
    const owner=session?.user?.id;
    const generation=++billRequest;
    const dialog=$('billDialog'), photo=$('billPhoto'), status=$('billStatus');
    if(photo.src)URL.revokeObjectURL(photo.src);
    photo.removeAttribute('src');
    photo.hidden=true;
    if(status)status.textContent='बिल खुल रहा है…';
    if($('billNav')){
      $('billNav').hidden=names.length<2;
      $('billPage').textContent=(index+1)+' / '+names.length;
      $('billPrev').disabled=index===0;
      $('billNext').disabled=index>=names.length-1;
      $('billPrev').onclick=()=>window.viewExpenseBill(id,index-1);
      $('billNext').onclick=()=>window.viewExpenseBill(id,index+1);
    }
    if(!dialog.open)dialog.showModal();
    try{
      const image=await request(billPath(owner,names[index]),{asBlob:true});
      if(session?.user?.id!==owner||generation!==billRequest||!dialog.open)return;
      photo.src=URL.createObjectURL(image);
      await photo.decode();
      if(generation!==billRequest||!dialog.open)return;
      if(status)status.textContent='';
      photo.hidden=false;
    }catch(error){
      if(generation!==billRequest)return;
      if(status)status.textContent='बिल नहीं खुला। इंटरनेट जाँचकर फिर खोलें।';
      else showToast(error.message);
    }
  };
  $('billDialog')?.addEventListener('close',()=>{
    ++billRequest;
    const photo=$('billPhoto');
    if(photo.src)URL.revokeObjectURL(photo.src);
    photo.removeAttribute('src');
  });

  async function run(action) {
    if (busy) return;
    busy = true;
    gate.querySelectorAll('button').forEach(button => button.disabled = true);
    actions.querySelectorAll('button').forEach(button => button.disabled = true);
    (session?status:feedback).textContent = 'क्लाउड से जुड़ रहे हैं…';
    try { show(await action()); }
    catch (error) { show(error instanceof TypeError ? 'कनेक्शन उपलब्ध नहीं है। दोबारा कोशिश करें।' : error.message); }
    finally {
      busy = false;
      gate.querySelectorAll('button').forEach(button => button.disabled = false);
      actions.querySelectorAll('button').forEach(button => button.disabled = false);
    }
  }

  form.onsubmit = event => {
    event.preventDefault();
    run(async () => {
      const address=$('accountEmail').value.trim().toLowerCase();
      if(email&&address.endsWith('@'+mobileAliasDomain)) throw new Error('इस अकाउंट के लिए मोबाइल नंबर से लॉग इन करें।');
      const phoneNumber=email?'':mobile($('accountPhone').value);
      const legacyEmail=email?address:'number-'+phoneNumber.slice(1)+'@'+mobileAliasDomain;
      const credentials=email?{email:address,password:password.value}:{phone:phoneNumber,password:password.value};
      if(signup){
        const name=$('accountName').value.trim();
        if(!name) throw new Error('अपना पूरा नाम लिखें।');
        if(password.value!==$('confirmPassword').value) {
          $('confirmPassword').focus();
          throw new Error('दोनों पासवर्ड एक जैसे लिखें।');
        }
        // Keep mobile signup OTP-free through the existing internal email alias.
        const account=await request('/auth/v1/signup',{method:'POST',payload:{email:legacyEmail,password:password.value,data:{full_name:name}}});
        if(!account.access_token) throw new Error('अकाउंट सक्रिय नहीं हुआ। Supabase में email/phone confirmation बंद होना चाहिए।');
        await start(account);
      }else{
        if(email){
          await start(await request('/auth/v1/token?grant_type=password',{method:'POST',payload:credentials}));
        }else{
          try {
            await start(await request('/functions/v1/vivah-mobile-login',{method:'POST',payload:{phone:phoneNumber,password:password.value}}));
          } catch (error) {
            // Backward compatibility for mobile accounts created before phone linking.
            if(error.message!=='मोबाइल नंबर या ईमेल और पासवर्ड जाँचें।') throw error;
            await start(await request('/auth/v1/token?grant_type=password',{method:'POST',payload:{email:legacyEmail,password:password.value}}));
          }
        }
      }
      form.reset();
      revealPassword(false);
      offerInstall();
    });
  };
  $('accountLogin').onclick = () => setMode(false,email);
  $('accountToggle').onclick = () => setMode(true,email);
  $('accountPhoneToggle').onclick=()=>setMode(signup,false);
  $('accountEmailToggle').onclick=()=>setMode(signup,true);
  $('passwordReveal').onclick=()=>revealPassword(password.type==='password');
  refreshButton.onclick=$('cloudSave').onclick=()=>scheduleSync(0,true);
  document.getElementById('cloudLoad').onclick = () => run(async () => {
    const [backup] = await request(endpoint()+'?select=payload,saved_at&'+scope()+'&limit=1');
    if (!backup) return 'इस खाते में अभी कोई क्लाउड बैकअप नहीं है।';
    if (!validDiary(backup.payload)) throw new Error('क्लाउड बैकअप का फ़ॉर्मेट सही नहीं है।');
    const stamp = new Date(backup.saved_at).toLocaleString('hi-IN');
    openConfirm('क्लाउड बैकअप वापस लाएँ?', 'इस डिवाइस का हिसाब '+stamp+' वाले बैकअप से बदल जाएगा।', () => {
      db = { loans:[], budget:0, ...backup.payload };
      remember(normalized(backup.payload));
      persist();
      show('क्लाउड बैकअप वापस आ गया।');
    });
  });
  $('cloudLogout').onclick = async () => {
    const account=session?.user.id;
    if(!account)return;
    while(busy && session?.user.id===account)await new Promise(resolve=>setTimeout(resolve,80));
    if(session?.user.id!==account)return;
    await run(async () => {
      try { await request('/auth/v1/logout?scope=local',{method:'POST'}); }
      finally { end(); }
    });
  };
  setMode(false,false);
  Vivah.api('/rest/v1/rpc/vk_public_settings',{},null).then(settings=>{window.vkPublic=settings;Vivah.apply(settings);$('accountToggle').hidden=settings.registration===false;}).catch(()=>{});
  window.scheduleDiarySync=scheduleSync;
  window.addEventListener('online',()=>scheduleSync(0));
  window.addEventListener('focus',()=>scheduleSync(0));
  document.addEventListener('visibilitychange',()=>{if(!document.hidden)scheduleSync(0);});
  setInterval(()=>{if(session&&!document.hidden&&!busy)scheduleSync(0);},20000);
  let cached;
  try { cached=JSON.parse(sessionStorage.getItem(sessionKey)||'null'); } catch {}
  if(cached?.access_token && cached.user?.id && Number(cached.expires_at)*1000>Date.now()+30000) {
    run(()=>start(cached));
  } else if(cached?.refresh_token) run(async () => {
    try { await start(await request('/auth/v1/token?grant_type=refresh_token',{method:'POST',payload:{refresh_token:cached.refresh_token}})); }
    catch(error) {
      if(error instanceof TypeError) return 'इंटरनेट मिलने पर डायरी फिर खोलें या लॉग इन करें।';
      end();
      return 'फिर से लॉग इन करें।';
    }
  });
})();
