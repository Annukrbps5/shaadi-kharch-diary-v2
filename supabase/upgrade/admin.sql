create function vk.connect(a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid(); sid uuid=(auth.jwt()->>'session_id')::uuid; inst uuid=(a->>'installation')::uuid; cap int;
begin
 if not vk.session_valid() or inst is null then raise insufficient_privilege; end if;
 perform pg_advisory_xact_lock(hashtextextended(who::text,11));
 select installation into inst from vk.bindings where session_id=sid and owner=who;
 if not found then inst=(a->>'installation')::uuid;end if;
 cap=(vk.rules(who)->>'devices')::int;
 if cap is not null and not exists(select 1 from vk.devices where owner=who and installation=inst)
  and (select count(*) from vk.devices where owner=who)>=cap then raise exception 'Device limit reached';end if;
 insert into vk.devices values(who,inst,left(coalesce(nullif(a->>'label',''),'Device'),120),now()) on conflict(owner,installation) do update set last_seen=excluded.last_seen;
 insert into vk.bindings values(sid,who,inst) on conflict do nothing;
 return vk.context();
end $$;
create function vk.admin_users(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid; old_value jsonb; new_value jsonb;result jsonb; sid uuid; why text; role text; arr text[];s text;
begin
 if op='users' then
  perform vk.require_perm('users.read');
  select coalesce(jsonb_agg(to_jsonb(sq) order by created_at desc,id),'[]') into result from (
   select u.id,u.raw_user_meta_data->>'full_name' as name,u.email,coalesce(nullif('+'||ltrim(coalesce(u.phone,''),'+'),'+'),(select m.phone from public.vivah_mobile_login_map m where m.email=u.email limit 1),case when u.email like 'number-%@mobile.shaadi-kharch-diary-three.vercel.app' then '+'||split_part(substr(u.email,8),'@',1) end) as phone,u.created_at,u.last_sign_in_at,coalesce(v.status,'active') status,
    vk.active_plan(u.id) plan,st.role_code,case when d.user_id is null then 'empty' when rv.snapshot_at=d.saved_at then 'reviewed' else 'pending' end review from auth.users u left join vk.accounts v on v.user_id=u.id left join vk.staff st on st.user_id=u.id left join public.diary_backups d on d.user_id=u.id left join vivah_internal.reviews rv on rv.user_id=u.id
   where (coalesce(a->>'q','')='' or concat_ws(' ',u.raw_user_meta_data->>'full_name',u.email,u.phone,u.id::text) ilike '%'||left(a->>'q',120)||'%')
   and (nullif(a->>'status','') is null or coalesce(v.status,'active')=a->>'status') and (nullif(a->>'plan','') is null or vk.active_plan(u.id)=a->>'plan')
   and (nullif(a->>'review','') is null or a->>'review'=case when d.user_id is null then 'empty' when rv.snapshot_at=d.saved_at then 'reviewed' else 'pending' end)
   order by u.created_at desc,u.id limit 50 offset greatest(0,coalesce((a->>'offset')::int,0)))sq;return result;
 elsif op='devices' then
  if who is distinct from auth.uid() then perform vk.require_perm('users.read');end if;
  select coalesce(jsonb_agg(to_jsonb(sq)),'[]') into result from (select d.installation,d.label,d.last_seen,b.session_id, s.created_at,
   (bl.session_id is not null or s.id is null) as revoked from vk.devices d left join vk.bindings b using(owner,installation) left join auth.sessions s on s.id=b.session_id
   left join vk.session_blocks bl on bl.session_id=s.id where d.owner=who)sq;return result;
 elsif op='roles' then perform vk.require_perm('roles.manage');select jsonb_agg(to_jsonb(r) order by code) into result from vk.roles r;return result;
 end if;
 why=vk.reason(a->>'reason');
 if op='revoke_device' then
  if who is distinct from auth.uid() then perform vk.require_perm('users.manage');end if;
  perform pg_advisory_xact_lock(hashtextextended(who::text,11));
  select to_jsonb(d) into old_value from vk.devices d where owner=who and installation=(a->>'id')::uuid;
  if not found then raise exception 'Unknown device';end if;
  insert into vk.session_blocks select session_id,owner,now() from vk.bindings where owner=who and installation=(a->>'id')::uuid on conflict do nothing;
  delete from vk.devices where owner=who and installation=(a->>'id')::uuid;new_value='{"revoked":true}';
 elsif op='set_role' then
  perform vk.require_perm('roles.manage');
  if who=auth.uid() or who is null then raise insufficient_privilege;end if;
  select to_jsonb(st) into old_value from vk.staff st where user_id=who;
  role=nullif(a->>'role','');
  if role is null then delete from vk.staff where user_id=who;
  else insert into vk.staff values(who,role) on conflict(user_id) do update set role_code=excluded.role_code;end if;
  new_value=jsonb_build_object('role',role);
 elsif op='custom_role' then
  perform vk.require_perm('roles.manage');role=a->>'role';
  if role in ('super_admin','admin','support_admin','legacy_reader') then raise exception 'Built-in role';end if;
  select coalesce(array_agg(value),'{}') into arr from jsonb_array_elements_text(a->'permissions');
  if not(arr <@ array['users.read','users.manage','health.repair','finance.read','finance.correct','billing.manage','support.manage','reports.read','config.edit','notify.send','health.read','audit.read']) then raise exception 'Unsupported permission';end if;
  select to_jsonb(r) into old_value from vk.roles r where code=role;
  insert into vk.roles values(role,arr) on conflict(code) do update set permissions=excluded.permissions;new_value=jsonb_build_object('role',role,'permissions',arr);
 elsif op in ('account_status','overrides','profile') then
  perform vk.require_perm('users.manage');
  if who=auth.uid() or who is null then raise insufficient_privilege;end if;
  if exists(select 1 from vk.staff where user_id=who) then perform vk.require_perm('roles.manage');end if;
  insert into vk.accounts(user_id) values(who) on conflict do nothing;
  select to_jsonb(t) into old_value from vk.accounts t where user_id=who for update;
  if op='account_status' then
   update vk.accounts set status=a->>'status',updated_at=now() where user_id=who;
   if a->>'status'<>'active' then insert into vk.session_blocks select id,who,now() from auth.sessions where user_id=who on conflict do nothing;end if;
  elsif op='overrides' then update vk.accounts set overrides=vk.validate_rules(a->'rules'),override_until=nullif(a->>'until','')::timestamptz,updated_at=now() where user_id=who;
  else
   if jsonb_typeof(a->'profile') is distinct from 'object' or length((a->'profile')::text)>4000 or (a->'profile')-array['city','note','display_name']<>'{}' then raise exception 'Unsupported profile fields';end if;
   update vk.accounts set profile=a->'profile',updated_at=now() where user_id=who;
  end if;
  select to_jsonb(t) into new_value from vk.accounts t where user_id=who;
 else raise exception 'Unknown user operation';end if;
 perform vk.log(op,who,why,old_value,new_value);return coalesce(new_value,'{}');
end $$;
create function vk.report(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; who uuid=(a->>'owner')::uuid; w uuid=coalesce((a->>'wedding')::uuid,who); why text;
begin
 if op='diary_review' then
  perform vk.require_perm('finance.read');why=vk.reason(a->>'reason');
  if not vk.owns_wedding(who,w) then raise insufficient_privilege; end if;
  perform vk.log(op,who,why,null,jsonb_build_object('wedding',w));
  select jsonb_build_object('payload',d.payload,'stamp',d.saved_at,'voids',(select coalesce(jsonb_agg(entry_id),'[]') from vk.voids where owner=who and wedding_id=w)) into result from vk.diary(who,w)d;
 elsif op='audit' then
  perform vk.require_perm('audit.read');select coalesce(jsonb_agg(to_jsonb(s) order by id desc),'[]') into result from
   (select id,actor,subject,action,reason,at,before_value,after_value from vk.audit where who is null or subject=who order by id desc limit 50 offset greatest(0,coalesce((a->>'offset')::int,0)))s;
 elsif op='health' then
  perform vk.require_perm('health.read');
  result=jsonb_build_object('checked_at',clock_timestamp(),'db',current_database(),'db_bytes',pg_database_size(current_database()),
   'protected_diaries',(select relrowsecurity from pg_class where oid='public.diary_backups'::regclass),
   'private_bills',(select not public from storage.buckets where id='vivah-expense-bills'),
   'storage_bytes',(select coalesce(sum((metadata->>'size')::bigint),0) from storage.objects where bucket_id in ('vivah-expense-bills','vivah-wedding-documents')),
   'last_snapshot',(select max(created_at) from vk.snapshots),'snapshots',(select count(*) from vk.snapshots),
   'jobs',(select coalesce(jsonb_agg(to_jsonb(j)),'[]') from vk.jobs j));
 elsif op='usage' then
  perform vk.require_perm('reports.read');
  select coalesce(jsonb_agg(to_jsonb(s)),'[]') into result from (select feature,sum(uses) uses,count(distinct owner) users from vk.activity where day>=current_date-30 group by feature order by sum(uses) desc)s;
 else
  perform vk.require_perm('reports.read');
  select jsonb_build_object('users',count(*),'active',count(*) filter(where coalesce(t.status,'active')='active'),'inactive',count(*) filter(where coalesce(t.status,'active')<>'active'),
   'today',count(*) filter(where u.created_at>=date_trunc('day',now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'),
   'month',count(*) filter(where u.created_at>=date_trunc('month',now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'),
   'free',count(*) filter(where vk.active_plan(u.id)='free'),'subscribed',count(*) filter(where vk.active_plan(u.id)<>'free'),
   'expired',(select count(*) from vk.subscriptions where valid_until<=now() and cancelled_at is null),
   'revenue_paise',(select coalesce(sum(case when kind='payment' then amount else -amount end),0) from vk.payments),
   'open_tickets',(select count(*) from vk.tickets where status='pending')) into result from auth.users u left join vk.accounts t on t.user_id=u.id;
 end if;return result;
end $$;
create function vk.gateway(op text,a jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
declare out_value jsonb;request_key uuid; prior vk.requests;
begin
 if auth.uid() is null or jsonb_typeof(a)<>'object' or length(a::text)>250000 then raise insufficient_privilege;end if;
 if op='connect' then return vk.connect(a);end if;
 if not vk.active() then raise insufficient_privilege;end if;
 if op='context' then return vk.context();end if;
 if a?'request_id' then
  request_key=(a->>'request_id')::uuid;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text||request_key::text,31));
  select * into prior from vk.requests where actor=auth.uid() and id=request_key;
  if found then
   if prior.action<>op or prior.arguments<>a then raise exception 'Idempotency key already used';end if;
   -- A replay only acknowledges completion; it cannot reveal data after a role change.
   return jsonb_build_object('already_applied',true);
  end if;
 end if;
 case
 when op in ('vendors','save_vendor','documents','attach_document') then out_value=vk.directory(op,a);
 when op='doctor' then out_value=vk.doctor(a);
 when op='report_error' then out_value=vk.report_error(a);
 when op='mark_review' then out_value=vk.mark_review(a);
 when op='security_report' then out_value=vk.security_report();
 when op='review_extras' then out_value=vk.review_extras(a);
 when op in ('correct_wedding','correct_gift','cancel_gift','restore_gift') then out_value=vk.correct_extra(op,a);
 when op='user_detail' then out_value=vk.user_detail(a);
 when op='metric' then out_value=vk.metric(a);
 when op='owner_export' then out_value=vk.owner_export();
 when op='annotate_record' then out_value=vk.annotate(a);
 when op='identity_begin' then out_value=vk.identity_begin(a);
 when op in ('weddings','save_wedding') then out_value=vk.weddings_api(op,a);
 when op in ('gifts','add_gift') then out_value=vk.gifts_api(op,a);
 when op in ('tickets','open_ticket','ticket_thread','reply','ticket_status') then out_value=vk.tickets_api(op,a);
 when op in ('messages','mark_read','send_notice','notice_history') then out_value=vk.inbox_api(op,a);
 when op in ('config','save_draft','publish_config','rollback_config') then out_value=vk.config_api(op,a);
 when op in ('plans','invoices','invoice_detail','subscription','save_plan','save_coupon','issue_invoice','activate_plan','cancel_plan','extend_plan','take_payment','refund') then out_value=vk.billing_api(op,a);
 when op in ('snapshots','backup_now','restore_snapshot') then out_value=vk.backups_api(op,a);
 when op in ('correct_entry','cancel_entry','restore_entry') then out_value=vk.correct(op,a);
 when op in ('users','roles','set_role','custom_role','devices','revoke_device','profile','account_status','overrides') then out_value=vk.admin_users(op,a);
 when op in ('dashboard','audit','diary_review','health','usage') then out_value=vk.report(op,a);
 when op='track' then
  if a->>'feature' not in ('overview','expense','borrow','loan','repay','shagun','records','billing','support','wallet') then raise exception 'Unknown module';end if;
  insert into vk.activity values(auth.uid(),current_date,a->>'feature',1) on conflict(owner,day,feature) do update set uses=vk.activity.uses+1;out_value='true';
 else raise exception 'Unknown operation';end case;
 if request_key is not null then insert into vk.requests values(auth.uid(),request_key,op,a,'{}');end if;
 return out_value;
end $$;
create function public.vk_api(op text,a jsonb default '{}') returns jsonb language sql security invoker set search_path='' as $$select vk.gateway(op,a)$$;
revoke all on all functions in schema vk from public,anon,authenticated;
revoke all on all tables in schema vk from public,anon,authenticated;
revoke all on all sequences in schema vk from public,anon,authenticated;
revoke all on function public.vk_api(text,jsonb) from public,anon,authenticated;
grant execute on function public.vk_api(text,jsonb),vk.gateway(text,jsonb),vk.legacy_console(text,uuid,text,integer,timestamptz),vk.active(),vk.document_access(text) to authenticated;
grant execute on function vk.public_settings() to anon,authenticated;
