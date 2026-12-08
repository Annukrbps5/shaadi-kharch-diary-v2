-- Supporting operations are called inside the authorised gateway.
create function vk.user_detail(a jsonb) returns jsonb language plpgsql stable set search_path='' as $$
declare who uuid=(a->>'owner')::uuid; acc vk.accounts; usage jsonb;
begin
 perform vk.require_perm('users.read');
 select * into acc from vk.accounts where user_id=who;
 select coalesce(jsonb_agg(to_jsonb(t)),'[]') into usage from (select day,feature,uses from vk.activity where owner=who order by day desc limit 30)t;
 return jsonb_build_object('profile',coalesce(acc.profile,'{}'),'overrides',coalesce(acc.overrides,'{}'),'override_until',acc.override_until,'activity',usage);
end $$;
create function vk.metric(a jsonb) returns jsonb language plpgsql stable set search_path='' as $$
declare k text=a->>'metric';r jsonb;
begin
 perform vk.require_perm('reports.read');
 if k='revenue_paise' then
  select coalesce(jsonb_agg(to_jsonb(t)),'[]') into r from (select to_char(created_at at time zone 'Asia/Kolkata','YYYY-MM') label,(sum(case when kind='payment' then amount else -amount end)/100.0)::text||' INR' value from vk.payments group by 1 order by 1 desc limit 24)t;
 elsif k='open_tickets' then
  select coalesce(jsonb_agg(to_jsonb(t)),'[]') into r from (select priority label,count(*) value from vk.tickets where status='pending' group by priority)t;
 elsif k='expired' then
  select coalesce(jsonb_agg(to_jsonb(t)),'[]') into r from (select plan label,count(*) value from vk.subscriptions where cancelled_at is null and valid_until<=now() group by 1)t;
 elsif k in ('users','today','month','active','inactive','free','subscribed') then
  select coalesce(jsonb_agg(to_jsonb(t)),'[]') into r from (
   select to_char(u.created_at at time zone 'Asia/Kolkata','YYYY-MM-DD') label,count(*) value from auth.users u left join vk.accounts x on x.user_id=u.id
   where case k when 'today' then (u.created_at at time zone 'Asia/Kolkata')::date=(now() at time zone 'Asia/Kolkata')::date
    when 'month' then date_trunc('month',u.created_at at time zone 'Asia/Kolkata')=date_trunc('month',now() at time zone 'Asia/Kolkata')
    when 'active' then coalesce(x.status,'active')='active' when 'inactive' then coalesce(x.status,'active')<>'active'
    when 'free' then vk.active_plan(u.id)='free' when 'subscribed' then vk.active_plan(u.id)<>'free' else true end
   group by 1 order by 1 desc limit 120)t;
 else raise exception 'Unknown metric';end if;return r;
end $$;
create function vk.owner_export() returns jsonb language plpgsql stable set search_path='' as $$
declare who uuid=auth.uid();
begin
 perform vk.own_module('exports');
 return jsonb_build_object('format',1,'exported_at',now(),'account',who,'weddings',vk.weddings_api('weddings','{}'),
 'diaries',(select coalesce(jsonb_agg(to_jsonb(d)),'[]') from (select user_id as wedding_id,payload,saved_at from public.diary_backups where user_id=who
 union all select wedding_id,payload,saved_at from public.vk_wedding_diaries where user_id=who)d),
 'gifts',(select coalesce(jsonb_agg(to_jsonb(g)),'[]') from vk.gifts g where owner=who),
 'subscriptions',(select to_jsonb(s) from vk.subscriptions s where user_id=who),
 'invoices',(select coalesce(jsonb_agg(to_jsonb(i)),'[]') from vk.invoices i where owner=who),
 'payments',(select coalesce(jsonb_agg(to_jsonb(p)),'[]') from vk.payments p join vk.invoices i on i.id=p.invoice_id where i.owner=who),
 'tickets',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from vk.tickets t where owner=who),
 'vendors',(select coalesce(jsonb_agg(to_jsonb(v)),'[]') from vk.vendors v where owner=who),
 'documents',(select coalesce(jsonb_agg(to_jsonb(d)),'[]') from vk.documents d where owner=who),
 'replies',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from vk.replies r join vk.tickets t on t.id=r.ticket_id where t.owner=who));
end $$;
create function vk.annotate(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid;w uuid=coalesce((a->>'wedding')::uuid,who);s text=a->>'section'; reason text=vk.reason(a->>'reason');
 body jsonb;stamp timestamptz;before_row jsonb;after_row jsonb;idx int;
begin
 perform vk.require_perm('finance.correct');
 if not vk.owns_wedding(who,w) or s not in ('loans','entries') or s is null then raise insufficient_privilege;end if;
 if jsonb_typeof(a->'note') is distinct from 'string' or length(a->>'note')>4000 then raise exception 'Invalid note';end if;
 select * into body,stamp from vk.diary(who,w);
 select value,(n-1)::int into strict before_row,idx from jsonb_array_elements(body->s) with ordinality x(value,n) where value->>'id'=a->>'id';
 after_row=before_row||jsonb_build_object('note',a->>'note');
 stamp=vk.change_diary(who,w,jsonb_set(body,array[s,idx::text],after_row),(a->>'stamp')::timestamptz);
 perform vk.log('annotate.'||s,who,reason,before_row,after_row);
 insert into vk.messages(id,audience,target,kind,title,body) values(gen_random_uuid(),'user',who,'correction','हिसाब के नोट में बदलाव',reason);
 return jsonb_build_object('stamp',stamp);
end $$;
-- Block new public registrations at Auth itself, including older clients. Admin intents must be server-signed metadata.
create function vk.guard_registration() returns trigger language plpgsql security definer set search_path='' as $$
declare intent text=to_jsonb(new)->'raw_app_meta_data'->>'vivah_admin_job';
begin
 if not coalesce((vk.live_settings()->>'registration')::boolean,true) and not exists(select 1 from vk.identity_jobs j where j.id::text=intent and j.operation='create' and j.completed_at is null) then
  raise exception 'Registrations are paused';end if;return new;
end $$;
create trigger vivah_registration before insert on auth.users for each row execute function vk.guard_registration();
-- Count the actual storage service metadata and serialize concurrent uploads for each diary owner.
create function vk.guard_object() returns trigger language plpgsql security definer set search_path='' as $$
declare who uuid;cap bigint;used bigint;added bigint;
begin
 if new.bucket_id not in ('vivah-expense-bills','vivah-wedding-documents') then return new;end if;
 who=split_part(new.name,'/',1)::uuid;
 if not vk.allowed(who,'attachments') then raise insufficient_privilege;end if;
 cap=(vk.rules(who)->>'storage_mb')::bigint*1048576;
 if cap is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(who::text,61));
 added=coalesce((new.metadata->>'size')::bigint,0);
 select coalesce(sum((o.metadata->>'size')::bigint),0) into used from storage.objects o where o.bucket_id in ('vivah-expense-bills','vivah-wedding-documents') and o.name like who::text||'/%' and o.id<>new.id;
 if used+added>cap then raise exception 'Receipt storage limit reached';end if;return new;
end $$;
create trigger vivah_bill_limit before insert or update of metadata,name on storage.objects for each row execute function vk.guard_object();

create table vk.expiry_notices(owner uuid references auth.users on delete cascade, valid_until timestamptz,primary key(owner,valid_until));
create unique index vk_scheduled_snapshot on vk.snapshots(owner,wedding_id,stamp) where source='scheduled';
create function vk.run_maintenance() returns void language plpgsql security definer set search_path='' as $$
declare s vk.subscriptions; inserted int=0; snap int=0; conf jsonb=vk.live_settings();
begin
 if not pg_try_advisory_xact_lock(739130215) then return;end if;
 insert into vk.jobs(job,last_started) values('scheduled backups and reminders',now()) on conflict(job) do update set last_started=now();
 begin
  if not exists(select 1 from vk.jobs where job='scheduled backups and reminders' and last_success>now()-make_interval(hours=>coalesce((conf->>'backupHours')::int,24))) then
   insert into vk.snapshots(owner,wedding_id,payload,stamp,source)
    select d.user_id,d.w,d.payload,d.saved_at,'scheduled' from (select user_id,user_id w,payload,saved_at from public.diary_backups union all select user_id,wedding_id,payload,saved_at from public.vk_wedding_diaries)d
    on conflict do nothing;get diagnostics snap=row_count;
   update vk.jobs set last_success=now() where job='scheduled backups and reminders';
  end if;
  for s in select * from vk.subscriptions where cancelled_at is null and valid_until>now() and valid_until<=now()+interval '7 days' loop
   insert into vk.expiry_notices values(s.user_id,s.valid_until) on conflict do nothing;
   if found then insert into vk.messages(id,audience,target,kind,title,body) values(gen_random_uuid(),'user',s.user_id,'subscription','सदस्यता की अवधि समाप्त होने वाली है',s.plan||' · '||to_char(s.valid_until at time zone 'Asia/Kolkata','YYYY-MM-DD'));inserted=inserted+1;end if;
  end loop;
  update vk.jobs set error=null,affected=snap+inserted where job='scheduled backups and reminders';
 exception when others then
  if not exists(select 1 from vk.jobs where job='scheduled backups and reminders' and error is not null) then
   insert into vk.messages(id,audience,target,kind,title,body)
    select gen_random_uuid(),'user',stf.user_id,'maintenance','Backup job needs attention','Open System health and review the last backup run.'
    from vk.staff stf join vk.roles r on r.code=stf.role_code where '*'=any(r.permissions) or 'health.read'=any(r.permissions);
  end if;
  update vk.jobs set error=sqlstate||' '||left(sqlerrm,300) where job='scheduled backups and reminders';
 end;
end $$;
do $$begin
 if exists(select 1 from pg_available_extensions where name='pg_cron') then
  create extension if not exists pg_cron;
  perform cron.schedule('vivah-diary-maintenance','12 * * * *','select vk.run_maintenance()');
 end if;
end $$;

create table vk.login_events(id bigint generated always as identity primary key,owner uuid references auth.users on delete set null,
 channel text not null check(channel in ('mobile','email')),success boolean not null,at timestamptz not null default clock_timestamp());
create index on vk.login_events(at desc);
create function vk.record_login(who uuid,channel_name text,ok boolean) returns void language sql security definer set search_path='' as $$
 insert into vk.login_events(owner,channel,success) values(who,channel_name,ok)
$$;
create function public.vk_record_login(who uuid,channel_name text,ok boolean) returns void language sql security invoker set search_path='' as $$select vk.record_login(who,channel_name,ok)$$;
revoke all on function public.vk_record_login(uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.vk_record_login(uuid,text,boolean),vk.record_login(uuid,text,boolean) to service_role;
create function vk.security_report() returns jsonb language plpgsql stable set search_path='' as $$
begin perform vk.require_perm('audit.read');
 return jsonb_build_object('events',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select owner,channel,success,at from vk.login_events order by id desc limit 100)x),
 'failed_24h',(select count(*) from vk.login_events where not success and at>=now()-interval '24 hours'),
 'revoked_24h',(select count(*) from vk.session_blocks where at>=now()-interval '24 hours'),
 'identity_jobs',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select id,operation,target,created_at from vk.identity_jobs where completed_at is null order by created_at desc limit 50)x));
end $$;
create function vk.review_extras(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid; w uuid=coalesce((a->>'wedding')::uuid,who);
begin
 perform vk.require_perm('finance.read');if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 perform vk.log('review.wedding_and_gifts',who,a->>'reason',null,jsonb_build_object('wedding',w));
 return jsonb_build_object('wedding',(select to_jsonb(t) from vk.weddings t where owner=who and id=w),
 'gifts',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from(select * from vk.gifts where owner=who and wedding_id=w order by event_date desc,id limit 100 offset greatest(0,coalesce((a->>'offset')::int,0)))t));
end $$;
create function vk.correct_extra(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid; w uuid=coalesce((a->>'wedding')::uuid,who);oldrow jsonb;newrow jsonb;why text=vk.reason(a->>'reason');
begin
 perform vk.require_perm('finance.correct');if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 if op='correct_wedding' then
  select to_jsonb(x) into oldrow from vk.weddings x where id=w and owner=who for update;
  if oldrow is distinct from nullif(a->'expected','null'::jsonb) then raise exception 'Wedding changed. Reload';end if;
  insert into vk.weddings as x(id,owner,name,event_date) values(w,who,a->>'name',nullif(a->>'date','')::date)
   on conflict(id) do update set name=excluded.name,event_date=excluded.event_date where x.owner=who returning to_jsonb(x) into strict newrow;
 else
  select to_jsonb(g) into strict oldrow from vk.gifts g where id=(a->>'id')::uuid and owner=who and wedding_id=w for update;
  if oldrow is distinct from a->'expected' then raise exception 'Gift changed. Reload';end if;
  if op='correct_gift' then
   update vk.gifts g set guest=a->>'guest',item=a->>'item',direction=a->>'direction',amount=(a->>'paise')::bigint,event_date=(a->>'date')::date
   where g.id=(a->>'id')::uuid and not g.voided returning to_jsonb(g) into strict newrow;
  else update vk.gifts g set voided=(op='cancel_gift') where g.id=(a->>'id')::uuid and g.voided is distinct from (op='cancel_gift') returning to_jsonb(g) into strict newrow;end if;
 end if;
 perform vk.log(op,who,why,oldrow,newrow);
 insert into vk.messages(id,audience,target,kind,title,body) values(gen_random_uuid(),'user',who,'correction','शादी के रिकॉर्ड में बदलाव',why);
 return newrow;
end $$;

create function vk.wallet_balances(payload jsonb) returns table(holder text,paise numeric) language sql immutable set search_path='' as $$
 select holder,sum(value) from (
   select m->>'name' holder,case when m->>'kind'='set' then (m->>'delta')::numeric else -(m->>'paisa')::numeric end value from jsonb_array_elements(coalesce(payload->'walletMoves','[]')) m
   union all select m->>'to',(m->>'paisa')::numeric from jsonb_array_elements(coalesce(payload->'walletMoves','[]')) m where m->>'kind'='transfer'
   union all select e->>'walletPayer',-round((e->>'amount')::numeric*100) from jsonb_array_elements(coalesce(payload->'entries','[]')) e where e->>'type' in ('expense','repay') and coalesce(e->>'walletPayer','')<>''
 ) ledger group by holder
$$;
create function vk.guard_balances() returns trigger language plpgsql security definer set search_path='' as $$
declare prior jsonb='{}'; model jsonb; initial numeric;p jsonb;interest numeric;principal numeric;paid numeric;
begin
 if tg_op='UPDATE' then prior=old.payload;end if;
 if new.payload->'entries' is not distinct from prior->'entries' and new.payload->'walletMoves' is not distinct from prior->'walletMoves' and new.payload->'loans' is not distinct from prior->'loans' then return new;end if;
 if exists(select 1 from vk.wallet_balances(new.payload) n left join vk.wallet_balances(prior) o using(holder) where n.paise<least(coalesce(o.paise,0),0)) then raise exception 'A holder balance would become negative. Refresh and review the payment';end if;
 for model in select value from jsonb_array_elements(coalesce(new.payload->'loans','[]')) where value->>'interestModel'='reducing' loop
  initial=round((model->>'principal')::numeric*100);paid=0;
  if initial<=0 or (model->>'rate')::numeric<0 then raise exception 'Invalid loan terms';end if;
  for p in select value from jsonb_array_elements(coalesce(new.payload->'entries','[]')) where value->>'loanId'=model->>'id' order by value->>'installmentDue',value->>'id' loop
   interest=round((initial-paid)*coalesce((model->>'rate')::numeric,0)/1200);
   principal=round((p->>'amount')::numeric*100)-interest;
   if principal<0 or paid+principal>initial or (p->>'interestPart')::numeric*100 is distinct from interest
    or (p->>'principalPart')::numeric*100 is distinct from principal then raise exception 'EMI allocation needs reconciliation';end if;
   paid=paid+principal;
  end loop;
  if round((model->>'paidPrincipal')::numeric*100) is distinct from paid then raise exception 'EMI principal balance mismatch';end if;
 end loop;return new;
end $$;
create trigger vk_validate_balances before insert or update of payload on public.diary_backups for each row execute function vk.guard_balances();
create trigger vk_validate_balances before insert or update of payload on public.vk_wedding_diaries for each row execute function vk.guard_balances();
alter table vk.snapshots add column checksum text;
create function vk.snapshot_checksum() returns trigger language plpgsql set search_path='' as $$
begin new.checksum=encode(sha256(convert_to(new.payload::text,'UTF8')),'hex');return new;end $$;
create trigger vk_checksum before insert on vk.snapshots for each row execute function vk.snapshot_checksum();
alter table vk.snapshots alter column checksum set not null;
create table vk.errors(owner uuid references auth.users on delete cascade,day date,screen text,kind text,last_seen timestamptz not null,hits int not null,primary key(owner,day,screen,kind));
create function vk.report_error(a jsonb) returns jsonb language plpgsql set search_path='' as $$
begin
 if a->>'screen' not in ('diary','admin','account') or a->>'kind' not in ('render','network','sync','form') then raise exception 'Unsupported error';end if;
 insert into vk.errors values(auth.uid(),current_date,a->>'screen',a->>'kind',now(),1)
 on conflict(owner,day,screen,kind) do update set last_seen=now(),hits=vk.errors.hits+1;
 return 'true';
end $$;
create function vk.doctor(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare samples int;broken int;bad int;checks jsonb;recover jsonb;latest timestamptz;
begin
 perform vk.require_perm('health.read');
 if a->>'repair'='snapshots' then
  perform vk.require_perm('health.repair');
  perform vk.reason(a->>'reason');perform vk.run_maintenance();
  perform vk.log('doctor.retry_maintenance',null,a->>'reason',null,(select to_jsonb(j) from vk.jobs j where job='scheduled backups and reminders'));
 end if;
 select count(*),count(*) filter(where checksum<>encode(sha256(convert_to(payload::text,'UTF8')),'hex')) into samples,broken from (select checksum,payload from vk.snapshots order by id desc limit 200)s;
 select count(*) into bad from (select i.id,i.subtotal,i.discount,coalesce(sum(case when m.kind='refund' then -m.amount else m.amount end),0) as net from vk.invoices i left join vk.payments m on i.id=m.invoice_id group by i.id order by i.id limit 500) i where net<0 or net>subtotal-discount;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]') into checks from (select screen,kind,sum(hits) hits,max(last_seen) last_seen from vk.errors where day>=current_date-7 group by screen,kind order by max(last_seen) desc)x;
 select jsonb_build_object('available',exists(select 1 from pg_extension where extname='pg_cron'),'last_run',(select to_jsonb(j) from vk.jobs j where job='scheduled backups and reminders')) into recover;
 return jsonb_build_object('snapshot_samples',samples,'invalid_snapshots',broken,'unbalanced_invoices_sample',bad,'errors',checks,'scheduler',recover,
 'api_time',clock_timestamp(),'authenticated',vk.session_valid(),'admin_mfa',vk.can('health.read'),
 'table_rls',(select jsonb_object_agg(c.relname,c.relrowsecurity) from pg_class c where c.oid in ('public.diary_backups'::regclass,'public.vk_wedding_diaries'::regclass,'storage.objects'::regclass)));
end $$;

create table vk.vendors(id uuid primary key,owner uuid not null references auth.users on delete cascade,wedding_id uuid not null,name text not null check(length(trim(name)) between 1 and 100),
 phone text not null default '' check(length(phone)<=32),notes text not null default '' check(length(notes)<=1500),unique(owner,wedding_id,name));
create index vk_vendors_owner on vk.vendors(owner,wedding_id);
create table vk.documents(id uuid primary key,owner uuid not null references auth.users on delete cascade,wedding_id uuid not null,title text not null check(length(trim(title)) between 1 and 160),
 object_name text not null unique,entry_id text,created_at timestamptz default now());
create index vk_documents_owner on vk.documents(owner,wedding_id);
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('vivah-wedding-documents','vivah-wedding-documents',false,10485760,array['application/pdf']);
create function vk.document_access(object_name text) returns boolean language sql stable security definer set search_path='' as $$
 select vk.active() and vk.allowed(auth.uid(),'attachments') and split_part(object_name,'/',1)=auth.uid()::text
 and exists(select 1 from (select auth.uid() id union all select w.id from vk.weddings w where w.owner=auth.uid()) t where t.id::text=split_part(object_name,'/',2))
$$;
create policy vk_document_read on storage.objects for select to authenticated using(bucket_id='vivah-wedding-documents' and vk.document_access(name));
create policy vk_document_add on storage.objects for insert to authenticated with check(bucket_id='vivah-wedding-documents' and vk.document_access(name) and name ~ '^[a-f0-9-]{36}/[a-f0-9-]{36}/[a-f0-9-]{36}[.]pdf$');
create function vk.directory(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid();w uuid=coalesce((a->>'wedding')::uuid,who);r jsonb;data jsonb;target_name text;
begin
 if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 if op in ('vendors','save_vendor') then
  perform vk.own_module('expense');select d.payload into data from vk.diary(who,w)d;
  if op='save_vendor' then
   insert into vk.vendors as x(id,owner,wedding_id,name,phone,notes) values((a->>'id')::uuid,who,w,trim(a->>'name'),coalesce(a->>'phone',''),coalesce(a->>'notes',''))
   on conflict(id) do update set phone=excluded.phone,notes=excluded.notes where x.owner=who and x.wedding_id=w and x.name=excluded.name returning to_jsonb(x) into strict r;return r;
  end if;
  with expenses as (select e->>'payee' name,sum((e->>'amount')::numeric) paid,sum(coalesce((e->>'pendingAmount')::numeric,0)) due from jsonb_array_elements(coalesce(data->'entries','[]')) e
   where e->>'type'='expense' and length(trim(coalesce(e->>'payee','')))>0 group by 1),vendors as (select * from vk.vendors where owner=who and wedding_id=w)
  select coalesce(jsonb_agg(to_jsonb(s) order by due desc,name),'[]') into r from (select coalesce(v.name,e.name) name,v.id,v.phone,v.notes,coalesce(e.paid,0) paid,coalesce(e.due,0) due from vendors v full join expenses e using(name))s;
 elsif op='documents' then
  perform vk.own_module('attachments');select coalesce(jsonb_agg(to_jsonb(t)),'[]') into r from (select id,title,object_name,entry_id,created_at from vk.documents where owner=who and wedding_id=w order by created_at desc limit 100 offset greatest(0,coalesce((a->>'offset')::int,0)))t;
 else
  perform vk.own_module('attachments');target_name=who::text||'/'||w::text||'/'||(a->>'id')::uuid::text||'.pdf';
  if not exists(select 1 from storage.objects where bucket_id='vivah-wedding-documents' and name=target_name) then raise exception 'Upload the document first';end if;
  if nullif(a->>'entry_id','') is not null then select d.payload into data from vk.diary(who,w)d;
   if not exists(select 1 from jsonb_array_elements(coalesce(data->'entries','[]')) e where e->>'id'=a->>'entry_id') then raise exception 'Unknown ledger entry';end if;end if;
  insert into vk.documents as x(id,owner,wedding_id,title,object_name,entry_id) values((a->>'id')::uuid,who,w,a->>'title',target_name,nullif(a->>'entry_id','')) returning to_jsonb(x) into r;
 end if;return r;
end $$;

create function vk.mark_review(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid;stamp timestamptz=(a->>'stamp')::timestamptz;oldrow jsonb;newrow jsonb;
begin
 perform vk.require_perm('finance.correct');perform vk.reason(a->>'reason');
 perform 1 from public.diary_backups where user_id=who and saved_at=stamp for share;if not found then raise exception 'Diary changed. Reload before reviewing';end if;
 select to_jsonb(r) into oldrow from vivah_internal.reviews r where user_id=who;
 insert into vivah_internal.reviews as r values(who,stamp,auth.uid()) on conflict(user_id) do update set snapshot_at=excluded.snapshot_at,reviewer=excluded.reviewer returning to_jsonb(r) into newrow;
 perform vk.log('mark_review',who,a->>'reason',oldrow,newrow);return 'true';
end $$;
