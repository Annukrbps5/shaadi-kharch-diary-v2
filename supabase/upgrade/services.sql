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
 if new.bucket_id<>'vivah-expense-bills' then return new;end if;
 who=split_part(new.name,'/',1)::uuid;
 if not vk.allowed(who,'attachments') then raise insufficient_privilege;end if;
 cap=(vk.rules(who)->>'storage_mb')::bigint*1048576;
 if cap is null then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(who::text,61));
 added=coalesce((new.metadata->>'size')::bigint,0);
 select coalesce(sum((o.metadata->>'size')::bigint),0) into used from storage.objects o where o.bucket_id=new.bucket_id and o.name like who::text||'/%' and o.id<>new.id;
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
 exception when others then update vk.jobs set error=sqlstate||' '||left(sqlerrm,300) where job='scheduled backups and reminders';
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
