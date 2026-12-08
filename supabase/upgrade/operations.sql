create function vk.tickets_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid(); staff boolean=coalesce(vk.can('support.manage'),false) and coalesce((a->>'console')::boolean,false);
 t vk.tickets; result jsonb; ticket uuid=(a->>'ticket')::uuid; why text;
begin
 if op='tickets' then
  select coalesce(jsonb_agg(to_jsonb(s) order by updated_at desc),'[]') into result from (select id,owner,kind,subject,priority,status,updated_at from vk.tickets
   where (owner=who or staff) and (nullif(a->>'status','') is null or status=a->>'status')
   order by updated_at desc limit 100 offset greatest(0,coalesce((a->>'offset')::int,0))) s;return result;
 elsif op='open_ticket' then
  insert into vk.tickets(id,owner,kind,subject,priority) values(ticket,who,a->>'kind',a->>'subject',coalesce(a->>'priority','normal'));
  insert into vk.replies(id,ticket_id,author,staff,body) values(gen_random_uuid(),ticket,who,false,a->>'body');
  return jsonb_build_object('id',ticket);
 end if;
 select * into t from vk.tickets where id=ticket and (staff or owner=who) for update;
 if not found then raise insufficient_privilege;end if;
 if op='ticket_thread' then
  select coalesce(jsonb_agg(to_jsonb(s) order by created_at,id),'[]') into result from (select id,staff,body,created_at from vk.replies where ticket_id=ticket) s;return result;
 elsif op='reply' then
  insert into vk.replies(id,ticket_id,author,staff,body) values((a->>'id')::uuid,ticket,who,staff,a->>'body');
  update vk.tickets set updated_at=clock_timestamp(),status='pending' where id=ticket;
 else
  perform vk.require_perm('support.manage');why=vk.reason(a->>'reason');
  update vk.tickets set priority=coalesce(a->>'priority',priority),status=coalesce(a->>'status',status),updated_at=clock_timestamp() where id=ticket;
  perform vk.log('ticket_status',t.owner,why,to_jsonb(t),jsonb_build_object('ticket',ticket,'status',a->>'status','priority',a->>'priority'));
 end if;return jsonb_build_object('id',ticket);
end $$;
create function vk.inbox_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid();result jsonb;
begin
 if op='send_notice' then
  perform vk.require_perm('notify.send');
  insert into vk.messages(id,audience,target,plan,kind,title,body,due_at) values((a->>'id')::uuid,a->>'audience',nullif(a->>'target','')::uuid,nullif(a->>'plan',''),
   coalesce(a->>'kind','update'),a->>'title',a->>'body',coalesce(nullif(a->>'due_at','')::timestamptz,now()));
  perform vk.log('send_notice',nullif(a->>'target','')::uuid,a->>'reason',null,a-'reason');return a->'id';
 elsif op='notice_history' then
  perform vk.require_perm('notify.send');
  select coalesce(jsonb_agg(to_jsonb(s) order by created_at desc),'[]') into result from
   (select m.*, (select count(*) from vk.receipts r where r.message_id=m.id) as read_count from vk.messages m order by created_at desc limit 100) s;return result;
 elsif op='mark_read' then
  insert into vk.receipts(message_id,owner) select id,who from vk.messages where id=(a->>'id')::uuid and due_at<=now()
   and (audience='all' or target=who or (audience='plan' and plan=vk.active_plan(who))) on conflict do nothing;
  return 'true'::jsonb;
 else
  select coalesce(jsonb_agg(to_jsonb(s) order by due_at desc),'[]') into result from
   (select m.id,m.title,m.body,m.kind,m.due_at,r.read_at from vk.messages m left join vk.receipts r on r.message_id=m.id and r.owner=who
    where m.due_at<=now() and (m.audience='all' or m.target=who or (m.audience='plan' and m.plan=vk.active_plan(who)))
    order by m.due_at desc limit 100) s;return result;
 end if;
end $$;
create function vk.validate_rules(r jsonb) returns jsonb language plpgsql immutable set search_path='' as $$
declare k text;v jsonb;
begin
 if jsonb_typeof(r) is distinct from 'object' then raise exception 'Expected a settings object';end if;
 for k,v in select * from jsonb_each(r) loop
  if k=any(array['transactions','storage_mb','devices','weddings_limit']) then
   if jsonb_typeof(v)<>'number' or v::text!~'^[0-9]{1,8}$' then raise exception 'Invalid feature limit';end if;
  elsif k=any(array['overview','expense','borrow','loan','repay','shagun','weddings','wallet','billing','reports','exports','backup','attachments']) then
   if jsonb_typeof(v)<>'boolean' then raise exception 'A module needs a boolean value';end if;
  else raise exception 'Unknown feature %',k;end if;
 end loop;return r;
end $$;
create function vk.config_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare c vk.config;v vk.versions; result jsonb;d jsonb;elem jsonb;k text;
begin
 perform vk.require_perm('config.edit');
 select * into c from vk.config for update;
 if op='config' then select coalesce(jsonb_agg(to_jsonb(s) order by id desc),'[]') into result from
    (select id,previous,created_at from vk.versions order by id desc limit 30)s;
  return jsonb_build_object('draft',c.draft,'revision',c.draft_revision,'live',c.live,'versions',result);
 end if;
 if c.draft_revision is distinct from (a->>'revision')::bigint then raise exception 'Settings changed. Reload the draft';end if;
 if op='save_draft' then
  d=a->'settings';
  if jsonb_typeof(d) is distinct from 'object' or length(d::text)>160000 or
   d-array['brand','accent','logo','defaultTheme','registration','maintenance','modules','rules','categories','paymentMethods','navigation','labels','banner','terms','privacy','faq','support','templates','backupHours'] <> '{}' or
   coalesce(length(trim(d->>'brand')),0) not between 1 and 64 or coalesce(d->>'accent','') !~ '^#[A-Fa-f0-9]{6}$'
   or coalesce(d->>'defaultTheme','') not in ('system','light','dark') then raise exception 'Invalid branding settings';end if;
  if coalesce(d->>'logo','')<>'' and (d->>'logo') !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' then raise exception 'Use an embedded PNG, JPEG or WebP logo';end if;
  foreach k in array array['registration','maintenance'] loop if jsonb_typeof(d->k) is distinct from 'boolean' then raise exception 'Invalid switch';end if;end loop;
  if d?'backupHours' and (coalesce(d->>'backupHours','') !~ '^[0-9]{1,3}
  foreach k in array array['modules','navigation','labels','templates'] loop
   if jsonb_typeof(d->k) is distinct from 'object' then raise exception 'Expected object for %',k;end if;
   for elem in select value from jsonb_each(d->k) loop
    if jsonb_typeof(elem)<>(case when k in ('modules','navigation') then 'boolean' else 'string' end) then raise exception 'Invalid settings value';end if;
   end loop;
  end loop;
  foreach k in array array['categories','paymentMethods'] loop
   if jsonb_typeof(d->k) is distinct from 'array' then raise exception 'Expected labels';end if;
   for elem in select * from jsonb_array_elements(d->k) loop if jsonb_typeof(elem)<>'string' then raise exception 'Expected a label';end if;end loop;
  end loop;
  update vk.config set draft=d,draft_revision=draft_revision+1;
  perform vk.log(op,null,a->>'reason',c.draft,d);return to_jsonb(c.draft_revision+1);
 end if;
 if op='rollback_config' then select settings into d from vk.versions where id=(a->>'id')::bigint;if not found then raise exception 'Version not found';end if;
 else d=c.draft;end if;
 insert into vk.versions(settings,previous,created_by) values(d,c.live,auth.uid()) returning * into v;
 update vk.config set live=v.id,draft=d,draft_revision=draft_revision+1;
 perform vk.log(op,null,a->>'reason',jsonb_build_object('id',c.live),jsonb_build_object('id',v.id));return to_jsonb(v.id);
end $$;
create function vk.billing_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid(); target uuid; staff boolean=coalesce((a->>'console')::boolean,false);p vk.plans;s vk.subscriptions;old_value jsonb;
 inv vk.invoices; paid bigint; amount bigint; disc bigint; result jsonb;coupon vk.coupons; iid uuid=(a->>'invoice')::uuid;
begin
 if op in ('plans','invoices','invoice_detail','subscription') then
  if staff then perform vk.require_perm('billing.manage');else perform vk.own_module('billing');end if;
  target=case when staff then (a->>'owner')::uuid else who end;
  if op='plans' then select coalesce(jsonb_agg(to_jsonb(q) order by price_paise),'[]') into result from (select * from vk.plans where offered or staff)q;
  elsif op='subscription' then select to_jsonb(t)||jsonb_build_object('effective',vk.active_plan(target)) into result from vk.subscriptions t where user_id=target;
   result=coalesce(result,jsonb_build_object('effective',vk.active_plan(target)));
  elsif op='invoices' then select coalesce(jsonb_agg(to_jsonb(q) order by issued_at desc),'[]') into result from (
   select i.*,coalesce(sum(case when m.kind='refund' then -m.amount else m.amount end),0) paid from vk.invoices i left join vk.payments m on m.invoice_id=i.id
   where (staff and target is null or i.owner=target) group by i.id order by i.issued_at desc limit 100)q;
  else
   select * into inv from vk.invoices where id=iid and (staff or owner=who);if not found then raise insufficient_privilege;end if;
   select jsonb_build_object('invoice',to_jsonb(inv),'payments',coalesce(jsonb_agg(to_jsonb(m) order by m.created_at) filter(where m.id is not null),'[]')) into result from vk.payments m where invoice_id=iid;
  end if;return result;
 end if;
 perform vk.require_perm('billing.manage');perform vk.reason(a->>'reason');target=(a->>'owner')::uuid;
 if op='save_plan' then
  select to_jsonb(t) into old_value from vk.plans t where code=a->>'code';
  insert into vk.plans values(a->>'code',a->>'name',(a->>'price_paise')::bigint,nullif(a->>'days','')::int,vk.validate_rules(a->'rules'),coalesce((a->>'offered')::boolean,false))
  on conflict(code) do update set name=excluded.name,price_paise=excluded.price_paise,days=excluded.days,rules=excluded.rules,offered=excluded.offered returning * into p;
  result=to_jsonb(p);
 elsif op='save_coupon' then
  select to_jsonb(t) into old_value from vk.coupons t where code=upper(a->>'code');
  insert into vk.coupons values(upper(a->>'code'),(a->>'discount_paise')::bigint,nullif(a->>'expires_at','')::timestamptz,coalesce((a->>'active')::boolean,true))
  on conflict(code) do update set discount_paise=excluded.discount_paise,expires_at=excluded.expires_at,active=excluded.active returning * into coupon;result=to_jsonb(coupon);
 elsif op in ('activate_plan','extend_plan','cancel_plan') then
  perform pg_advisory_xact_lock(hashtextextended(target::text,10));
  select * into s from vk.subscriptions where user_id=target;old_value=to_jsonb(s);
  if op='cancel_plan' then
   update vk.subscriptions set cancelled_at=now() where user_id=target returning * into s;if not found then raise exception 'No subscription';end if;
  elsif op='extend_plan' then
   if (a->>'days')::int not between 1 and 36500 or a->>'days' is null then raise exception 'Invalid extension';end if;
   update vk.subscriptions set valid_until=greatest(valid_until,now())+make_interval(days=>(a->>'days')::int),cancelled_at=null where user_id=target and valid_until is not null returning * into s;
   if not found then raise exception 'No fixed-term subscription';end if;
  else
   select * into strict p from vk.plans where code=a->>'plan';
   insert into vk.subscriptions values(target,p.code,now(),coalesce(nullif(a->>'until','')::timestamptz,now()+make_interval(days=>p.days)),coalesce((a->>'trial')::boolean,false),null,coalesce((a->>'discount_paise')::bigint,0))
    on conflict(user_id) do update set plan=excluded.plan,valid_from=excluded.valid_from,valid_until=excluded.valid_until,trial=excluded.trial,cancelled_at=null,discount_paise=excluded.discount_paise returning * into s;
  end if;result=to_jsonb(s);
 elsif op='issue_invoice' then
  select * into strict p from vk.plans where code=a->>'plan';
  select coalesce((select discount_paise from vk.subscriptions where user_id=target and plan=p.code and cancelled_at is null and (valid_until is null or valid_until>now())),0) into disc;
  if nullif(a->>'coupon','') is not null then select * into strict coupon from vk.coupons where code=upper(a->>'coupon') and active and (expires_at is null or expires_at>now());disc=disc+coupon.discount_paise;end if;
  insert into vk.invoices(id,owner,plan,item,subtotal,discount,due_at) values(iid,target,p.code,p.name,p.price_paise,least(disc,p.price_paise),nullif(a->>'due','')::date) returning * into inv;result=to_jsonb(inv);
 elsif op in ('take_payment','refund') then
  select * into strict inv from vk.invoices where id=iid for update;target=inv.owner;amount=(a->>'paise')::bigint;
  select coalesce(sum(case when kind='refund' then -m.amount else m.amount end),0) into paid from vk.payments m where m.invoice_id=iid;
  if amount is null or amount<=0 or (op='refund' and amount>paid) or (op='take_payment' and amount>inv.subtotal-inv.discount-paid) then raise exception 'Amount exceeds available balance';end if;
  insert into vk.payments(id,invoice_id,amount,kind,reference) values((a->>'id')::uuid,iid,amount,case when op='refund' then 'refund' else 'payment' end,a->>'reference');
  old_value=jsonb_build_object('paid',paid);result=jsonb_build_object('invoice',iid,'paise',amount,'reference',a->>'reference','paid',paid+case when op='refund' then -amount else amount end);
 end if;
 perform vk.log(op,target,a->>'reason',old_value,result);return result;
end $$;
create function vk.identity_begin(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare target_id uuid=(a->>'target')::uuid; task_id uuid=(a->>'id')::uuid; mode text=a->>'operation'; desired jsonb=a->'requested'; old_value jsonb;r vk.identity_jobs;
begin
 perform vk.require_perm('users.manage');perform vk.reason(a->>'reason');
 if mode not in ('create','update','reset') or mode is null or task_id is null or jsonb_typeof(desired) is distinct from 'object' or (desired-array['name','email','phone'])<>'{}' then raise exception 'Invalid identity request';end if;
 if mode='create' and target_id is not null or mode<>'create' and target_id is null then raise exception 'Missing or unexpected account';end if;
 if target_id=auth.uid() then raise insufficient_privilege;end if;
 if target_id is not null then
  if exists(select 1 from vk.staff where user_id=target_id) then perform vk.require_perm('roles.manage');end if;
  select jsonb_build_object('name',u.raw_user_meta_data->>'full_name','email',u.email,'phone',coalesce(nullif(u.phone,''),(select phone from public.vivah_mobile_login_map where email=u.email limit 1))) into old_value from auth.users u where u.id=target_id;
  if not found then raise exception 'Unknown user';end if;
 end if;
 if desired?'phone' and ((desired->>'phone') !~ '^[+][1-9][0-9]{7,14}$' or
 exists(select 1 from public.vivah_mobile_login_map m where m.phone=desired->>'phone' and lower(m.email) is distinct from lower(old_value->>'email')) or
 exists(select 1 from auth.users u where u.id is distinct from target_id and (u.phone=desired->>'phone' or u.email='number-'||substr(desired->>'phone',2)||'@mobile.shaadi-kharch-diary-three.vercel.app'))) then raise exception 'Phone unavailable';end if;
 insert into vk.identity_jobs(id,actor,target,operation,requested,reason,before_value) values(task_id,auth.uid(),target_id,mode,desired,vk.reason(a->>'reason'),old_value) on conflict do nothing returning * into r;
 if not found then raise exception 'Identity request already recorded. Check its status before retrying';end if;
 perform vk.log('identity.'||mode||'.requested',target_id,a->>'reason',old_value,desired);
 return jsonb_build_object('job',r.id,'before',old_value);
end $$;
create function vk.identity_finish(job_id uuid,who uuid,ok boolean) returns void language plpgsql security definer set search_path='' as $$
declare j vk.identity_jobs;u auth.users;after_value jsonb;
begin
 select * into strict j from vk.identity_jobs where id=job_id for update;
 if j.completed_at is not null then return;end if;
 if ok then
  if who is null or (j.target is not null and j.target<>who) then raise exception 'Invalid identity result';end if;
  select * into strict u from auth.users where id=who;
  after_value=jsonb_build_object('name',u.raw_user_meta_data->>'full_name','email',u.email,'phone',u.phone,'password_reset',j.operation='reset');
  if j.operation in ('create','update') then
   if j.requested?'phone' then
    delete from public.vivah_mobile_login_map where lower(email)=lower(j.before_value->>'email') and phone<>j.requested->>'phone';
    insert into public.vivah_mobile_login_map(phone,email) values(j.requested->>'phone',u.email) on conflict(phone) do update set email=excluded.email
      where lower(public.vivah_mobile_login_map.email) in (lower(u.email),lower(j.before_value->>'email'));
    if not found then raise exception 'Identity mapping needs reconciliation';end if;
   elsif j.requested?'email' then
    update public.vivah_mobile_login_map set email=u.email where lower(email)=lower(j.before_value->>'email');
   end if;
  end if;
  if j.operation in ('reset','update') then insert into vk.session_blocks select id,who,now() from auth.sessions where user_id=who on conflict do nothing;end if;
 end if;
 update vk.identity_jobs set completed_at=now(),outcome=case when ok then 'applied' else 'rejected' end,target=coalesce(who,target) where id=j.id;
 insert into vk.audit(actor,subject,action,reason,before_value,after_value) values(j.actor,coalesce(who,j.target),'identity.'||j.operation||case when ok then '.applied' else '.rejected' end,j.reason,j.before_value,after_value);
end $$;
create function public.vk_identity_finish(job_id uuid,who uuid,ok boolean) returns void language sql security invoker set search_path='' as $$select vk.identity_finish(job_id,who,ok)$$;
revoke all on function public.vk_identity_finish(uuid,uuid,boolean) from public,anon,authenticated;
grant usage on schema vk to service_role;
grant execute on function public.vk_identity_finish(uuid,uuid,boolean),vk.identity_finish(uuid,uuid,boolean) to service_role;
 or (d->>'backupHours')::int not between 1 and 168) then raise exception 'Backup interval must be 1–168 hours';end if;
  perform vk.validate_rules(coalesce(d->'rules','{}'));
  foreach k in array array['modules','navigation','labels','templates'] loop
   if jsonb_typeof(d->k) is distinct from 'object' then raise exception 'Expected object for %',k;end if;
   for elem in select value from jsonb_each(d->k) loop
    if jsonb_typeof(elem)<>(case when k in ('modules','navigation') then 'boolean' else 'string' end) then raise exception 'Invalid settings value';end if;
   end loop;
  end loop;
  foreach k in array array['categories','paymentMethods'] loop
   if jsonb_typeof(d->k) is distinct from 'array' then raise exception 'Expected labels';end if;
   for elem in select * from jsonb_array_elements(d->k) loop if jsonb_typeof(elem)<>'string' then raise exception 'Expected a label';end if;end loop;
  end loop;
  update vk.config set draft=d,draft_revision=draft_revision+1;
  perform vk.log(op,null,a->>'reason',c.draft,d);return to_jsonb(c.draft_revision+1);
 end if;
 if op='rollback_config' then select settings into d from vk.versions where id=(a->>'id')::bigint;if not found then raise exception 'Version not found';end if;
 else d=c.draft;end if;
 insert into vk.versions(settings,previous,created_by) values(d,c.live,auth.uid()) returning * into v;
 update vk.config set live=v.id,draft=d,draft_revision=draft_revision+1;
 perform vk.log(op,null,a->>'reason',jsonb_build_object('id',c.live),jsonb_build_object('id',v.id));return to_jsonb(v.id);
end $$;
create function vk.billing_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid(); target uuid; staff boolean=coalesce((a->>'console')::boolean,false);p vk.plans;s vk.subscriptions;old_value jsonb;
 inv vk.invoices; paid bigint; amount bigint; disc bigint; result jsonb;coupon vk.coupons; iid uuid=(a->>'invoice')::uuid;
begin
 if op in ('plans','invoices','invoice_detail','subscription') then
  if staff then perform vk.require_perm('billing.manage');else perform vk.own_module('billing');end if;
  target=case when staff then (a->>'owner')::uuid else who end;
  if op='plans' then select coalesce(jsonb_agg(to_jsonb(q) order by price_paise),'[]') into result from (select * from vk.plans where offered or staff)q;
  elsif op='subscription' then select to_jsonb(t)||jsonb_build_object('effective',vk.active_plan(target)) into result from vk.subscriptions t where user_id=target;
   result=coalesce(result,jsonb_build_object('effective',vk.active_plan(target)));
  elsif op='invoices' then select coalesce(jsonb_agg(to_jsonb(q) order by issued_at desc),'[]') into result from (
   select i.*,coalesce(sum(case when m.kind='refund' then -m.amount else m.amount end),0) paid from vk.invoices i left join vk.payments m on m.invoice_id=i.id
   where (staff and target is null or i.owner=target) group by i.id order by i.issued_at desc limit 100)q;
  else
   select * into inv from vk.invoices where id=iid and (staff or owner=who);if not found then raise insufficient_privilege;end if;
   select jsonb_build_object('invoice',to_jsonb(inv),'payments',coalesce(jsonb_agg(to_jsonb(m) order by m.created_at) filter(where m.id is not null),'[]')) into result from vk.payments m where invoice_id=iid;
  end if;return result;
 end if;
 perform vk.require_perm('billing.manage');perform vk.reason(a->>'reason');target=(a->>'owner')::uuid;
 if op='save_plan' then
  select to_jsonb(t) into old_value from vk.plans t where code=a->>'code';
  insert into vk.plans values(a->>'code',a->>'name',(a->>'price_paise')::bigint,nullif(a->>'days','')::int,vk.validate_rules(a->'rules'),coalesce((a->>'offered')::boolean,false))
  on conflict(code) do update set name=excluded.name,price_paise=excluded.price_paise,days=excluded.days,rules=excluded.rules,offered=excluded.offered returning * into p;
  result=to_jsonb(p);
 elsif op='save_coupon' then
  select to_jsonb(t) into old_value from vk.coupons t where code=upper(a->>'code');
  insert into vk.coupons values(upper(a->>'code'),(a->>'discount_paise')::bigint,nullif(a->>'expires_at','')::timestamptz,coalesce((a->>'active')::boolean,true))
  on conflict(code) do update set discount_paise=excluded.discount_paise,expires_at=excluded.expires_at,active=excluded.active returning * into coupon;result=to_jsonb(coupon);
 elsif op in ('activate_plan','extend_plan','cancel_plan') then
  perform pg_advisory_xact_lock(hashtextextended(target::text,10));
  select * into s from vk.subscriptions where user_id=target;old_value=to_jsonb(s);
  if op='cancel_plan' then
   update vk.subscriptions set cancelled_at=now() where user_id=target returning * into s;if not found then raise exception 'No subscription';end if;
  elsif op='extend_plan' then
   if (a->>'days')::int not between 1 and 36500 or a->>'days' is null then raise exception 'Invalid extension';end if;
   update vk.subscriptions set valid_until=greatest(valid_until,now())+make_interval(days=>(a->>'days')::int),cancelled_at=null where user_id=target and valid_until is not null returning * into s;
   if not found then raise exception 'No fixed-term subscription';end if;
  else
   select * into strict p from vk.plans where code=a->>'plan';
   insert into vk.subscriptions values(target,p.code,now(),coalesce(nullif(a->>'until','')::timestamptz,now()+make_interval(days=>p.days)),coalesce((a->>'trial')::boolean,false),null,coalesce((a->>'discount_paise')::bigint,0))
    on conflict(user_id) do update set plan=excluded.plan,valid_from=excluded.valid_from,valid_until=excluded.valid_until,trial=excluded.trial,cancelled_at=null,discount_paise=excluded.discount_paise returning * into s;
  end if;result=to_jsonb(s);
 elsif op='issue_invoice' then
  select * into strict p from vk.plans where code=a->>'plan';
  select coalesce((select discount_paise from vk.subscriptions where user_id=target and plan=p.code and cancelled_at is null and (valid_until is null or valid_until>now())),0) into disc;
  if nullif(a->>'coupon','') is not null then select * into strict coupon from vk.coupons where code=upper(a->>'coupon') and active and (expires_at is null or expires_at>now());disc=disc+coupon.discount_paise;end if;
  insert into vk.invoices(id,owner,plan,item,subtotal,discount,due_at) values(iid,target,p.code,p.name,p.price_paise,least(disc,p.price_paise),nullif(a->>'due','')::date) returning * into inv;result=to_jsonb(inv);
 elsif op in ('take_payment','refund') then
  select * into strict inv from vk.invoices where id=iid for update;target=inv.owner;amount=(a->>'paise')::bigint;
  select coalesce(sum(case when kind='refund' then -m.amount else m.amount end),0) into paid from vk.payments m where m.invoice_id=iid;
  if amount is null or amount<=0 or (op='refund' and amount>paid) or (op='take_payment' and amount>inv.subtotal-inv.discount-paid) then raise exception 'Amount exceeds available balance';end if;
  insert into vk.payments(id,invoice_id,amount,kind,reference) values((a->>'id')::uuid,iid,amount,case when op='refund' then 'refund' else 'payment' end,a->>'reference');
  old_value=jsonb_build_object('paid',paid);result=jsonb_build_object('invoice',iid,'paise',amount,'reference',a->>'reference','paid',paid+case when op='refund' then -amount else amount end);
 end if;
 perform vk.log(op,target,a->>'reason',old_value,result);return result;
end $$;
create function vk.identity_begin(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare target_id uuid=(a->>'target')::uuid; task_id uuid=(a->>'id')::uuid; mode text=a->>'operation'; desired jsonb=a->'requested'; old_value jsonb;r vk.identity_jobs;
begin
 perform vk.require_perm('users.manage');perform vk.reason(a->>'reason');
 if mode not in ('create','update','reset') or mode is null or task_id is null or jsonb_typeof(desired) is distinct from 'object' or (desired-array['name','email','phone'])<>'{}' then raise exception 'Invalid identity request';end if;
 if mode='create' and target_id is not null or mode<>'create' and target_id is null then raise exception 'Missing or unexpected account';end if;
 if target_id=auth.uid() then raise insufficient_privilege;end if;
 if target_id is not null then
  if exists(select 1 from vk.staff where user_id=target_id) then perform vk.require_perm('roles.manage');end if;
  select jsonb_build_object('name',u.raw_user_meta_data->>'full_name','email',u.email,'phone',coalesce(nullif(u.phone,''),(select phone from public.vivah_mobile_login_map where email=u.email limit 1))) into old_value from auth.users u where u.id=target_id;
  if not found then raise exception 'Unknown user';end if;
 end if;
 if desired?'phone' and ((desired->>'phone') !~ '^[+][1-9][0-9]{7,14}$' or
 exists(select 1 from public.vivah_mobile_login_map m where m.phone=desired->>'phone' and lower(m.email) is distinct from lower(old_value->>'email')) or
 exists(select 1 from auth.users u where u.id is distinct from target_id and (u.phone=desired->>'phone' or u.email='number-'||substr(desired->>'phone',2)||'@mobile.shaadi-kharch-diary-three.vercel.app'))) then raise exception 'Phone unavailable';end if;
 insert into vk.identity_jobs(id,actor,target,operation,requested,reason,before_value) values(task_id,auth.uid(),target_id,mode,desired,vk.reason(a->>'reason'),old_value) on conflict do nothing returning * into r;
 if not found then raise exception 'Identity request already recorded. Check its status before retrying';end if;
 perform vk.log('identity.'||mode||'.requested',target_id,a->>'reason',old_value,desired);
 return jsonb_build_object('job',r.id,'before',old_value);
end $$;
create function vk.identity_finish(job_id uuid,who uuid,ok boolean) returns void language plpgsql security definer set search_path='' as $$
declare j vk.identity_jobs;u auth.users;after_value jsonb;
begin
 select * into strict j from vk.identity_jobs where id=job_id for update;
 if j.completed_at is not null then return;end if;
 if ok then
  if who is null or (j.target is not null and j.target<>who) then raise exception 'Invalid identity result';end if;
  select * into strict u from auth.users where id=who;
  after_value=jsonb_build_object('name',u.raw_user_meta_data->>'full_name','email',u.email,'phone',u.phone,'password_reset',j.operation='reset');
  if j.operation in ('create','update') then
   if j.requested?'phone' then
    delete from public.vivah_mobile_login_map where lower(email)=lower(j.before_value->>'email') and phone<>j.requested->>'phone';
    insert into public.vivah_mobile_login_map(phone,email) values(j.requested->>'phone',u.email) on conflict(phone) do update set email=excluded.email
      where lower(public.vivah_mobile_login_map.email) in (lower(u.email),lower(j.before_value->>'email'));
    if not found then raise exception 'Identity mapping needs reconciliation';end if;
   elsif j.requested?'email' then
    update public.vivah_mobile_login_map set email=u.email where lower(email)=lower(j.before_value->>'email');
   end if;
  end if;
  if j.operation in ('reset','update') then insert into vk.session_blocks select id,who,now() from auth.sessions where user_id=who on conflict do nothing;end if;
 end if;
 update vk.identity_jobs set completed_at=now(),outcome=case when ok then 'applied' else 'rejected' end,target=coalesce(who,target) where id=j.id;
 insert into vk.audit(actor,subject,action,reason,before_value,after_value) values(j.actor,coalesce(who,j.target),'identity.'||j.operation||case when ok then '.applied' else '.rejected' end,j.reason,j.before_value,after_value);
end $$;
create function public.vk_identity_finish(job_id uuid,who uuid,ok boolean) returns void language sql security invoker set search_path='' as $$select vk.identity_finish(job_id,who,ok)$$;
revoke all on function public.vk_identity_finish(uuid,uuid,boolean) from public,anon,authenticated;
grant usage on schema vk to service_role;
grant execute on function public.vk_identity_finish(uuid,uuid,boolean),vk.identity_finish(uuid,uuid,boolean) to service_role;
