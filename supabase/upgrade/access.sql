create function vk.live_settings() returns jsonb language sql stable set search_path='' as $$
 select v.settings from vk.versions v join vk.config c on c.live=v.id
$$;
create function vk.active_plan(who uuid) returns text language sql stable set search_path='' as $$
 select coalesce((select plan from vk.subscriptions where user_id=who and cancelled_at is null and valid_from<=now()
    and (valid_until is null or valid_until>now())), 'free')
$$;
create function vk.rules(who uuid) returns jsonb language sql stable set search_path='' as $$
 select coalesce(vk.live_settings()->'rules','{}') || coalesce((select rules from vk.plans where code=vk.active_plan(who)),'{}') ||
 coalesce((select overrides from vk.accounts where user_id=who and (override_until is null or override_until>now())),'{}')
$$;
create function vk.session_valid() returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and exists(select 1 from auth.sessions s where s.user_id=auth.uid()
 and s.id=nullif(auth.jwt()->>'session_id','')::uuid and (s.not_after is null or s.not_after>now())
 and not exists(select 1 from vk.session_blocks b where b.session_id=s.id))
 and not exists(select 1 from vk.accounts where user_id=auth.uid() and status<>'active')
 and not exists(select 1 from auth.users where id=auth.uid() and banned_until>now())
 and (coalesce((vk.live_settings()->>'loginEnabled')::boolean,true) or exists(select 1 from vk.staff where user_id=auth.uid()))
$$;
create function vk.active() returns boolean language sql stable security definer set search_path='' as $$
 select vk.session_valid() and ((vk.rules(auth.uid())->>'devices') is null or exists(select 1 from vk.bindings b where b.owner=auth.uid() and b.session_id=(auth.jwt()->>'session_id')::uuid))
$$;
create function vk.can(perm text) returns boolean language sql stable set search_path='' as $$
 select vk.active() and (auth.jwt()->>'aal')='aal2' and exists(select 1 from vk.staff s join vk.roles r on s.role_code=r.code
 where s.user_id=auth.uid() and ('*'=any(r.permissions) or perm=any(r.permissions)))
$$;
create function vk.require_perm(perm text) returns void language plpgsql stable set search_path='' as $$
begin if not coalesce(vk.can(perm),false) then raise insufficient_privilege using message='An authorised administrator with MFA is required'; end if; end $$;
create function vk.reason(value text) returns text language plpgsql immutable set search_path='' as $$
begin if value is null or length(trim(value)) not between 3 and 600 then raise exception 'A reason of 3–600 characters is required'; end if;return trim(value);end $$;
create function vk.log(action text,target uuid,why text,old_value jsonb,new_value jsonb) returns void language sql set search_path='' as $$
 insert into vk.audit(actor,subject,action,reason,before_value,after_value) values(auth.uid(),target,action,vk.reason(why),old_value,new_value)
$$;
create function vk.allowed(who uuid,module text) returns boolean language sql stable set search_path='' as $$
 select coalesce((vk.live_settings()->'modules'->>module)::boolean,true)
 and coalesce((vk.rules(who)->>module)::boolean,true)
$$;
create function vk.own_module(module text) returns void language plpgsql stable set search_path='' as $$
begin
 if not vk.active() or not vk.allowed(auth.uid(),module) then raise insufficient_privilege using message='Feature access is restricted'; end if;
 if (vk.live_settings()->>'maintenance')::boolean then raise exception 'Maintenance in progress';end if;
end $$;
create function vk.owns_wedding(who uuid,w uuid) returns boolean language sql stable set search_path='' as $$
 select w=who or exists(select 1 from vk.weddings where id=w and owner=who)
$$;
create function vk.context() returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('user',auth.uid(),'settings',vk.live_settings(),'rules',vk.rules(auth.uid()),'plan',vk.active_plan(auth.uid()),
 'staff',exists(select 1 from vk.staff where user_id=auth.uid()),
 'permissions',case when vk.active() and (auth.jwt()->>'aal')='aal2' then
 coalesce((select to_jsonb(r.permissions) from vk.staff s join vk.roles r on r.code=s.role_code where s.user_id=auth.uid()),'[]') else '[]'::jsonb end)
$$;
create function vk.public_settings() returns jsonb language sql stable security definer set search_path='' as $$
 select vk.live_settings()-'rules'-'templates'
$$;
grant usage on schema vk to anon;
grant execute on function vk.public_settings() to anon,authenticated;
create function public.vk_public_settings() returns jsonb language sql stable security invoker set search_path='' as $$select vk.public_settings()$$;

revoke all on function public.vk_public_settings() from public;
grant execute on function public.vk_public_settings() to anon, authenticated;
grant execute on function vk.active() to authenticated;
create policy vk_active_diary on public.diary_backups as restrictive to authenticated using(vk.active()) with check(vk.active());
alter table public.vk_wedding_diaries enable row level security;
revoke all on public.vk_wedding_diaries from public,anon,authenticated;
grant select,insert,update on public.vk_wedding_diaries to authenticated;
create policy vk_owner on public.vk_wedding_diaries to authenticated using(user_id=(select auth.uid()) and (select vk.active()))
 with check(user_id=(select auth.uid()) and (select vk.active()));
create policy vk_active_receipts on storage.objects as restrictive to authenticated
 using(bucket_id<>'vivah-expense-bills' or (select vk.active()))
 with check(bucket_id<>'vivah-expense-bills' or (select vk.active()));

create function vk.guard_diary() returns trigger language plpgsql security definer set search_path='' as $$
declare prior jsonb='{}'; who uuid=new.user_id; scope uuid; section text; row_value jsonb; previous jsonb; feature text; cap bigint; count_records bigint;
begin
 if tg_op='UPDATE' then
  prior=old.payload;
  if new.user_id<>old.user_id then raise exception 'Owner cannot change'; end if;
 end if;
 if tg_table_name='diary_backups' then scope=who;else scope=new.wedding_id;end if;
 if auth.uid() is not null then
  if auth.uid()<>who then perform vk.require_perm('finance.correct');
  else
   if not vk.active() or (vk.live_settings()->>'maintenance')::boolean then raise insufficient_privilege; end if;
   if not vk.owns_wedding(who,scope) then raise insufficient_privilege; end if;
  end if;
 end if;
 if jsonb_typeof(new.payload)<>'object' then raise exception 'Invalid diary';end if;
 foreach section in array array['entries','loans','people','walletMoves'] loop
  if not(new.payload?section) and not(prior?section) then continue;end if;
  if jsonb_typeof(coalesce(new.payload->section,'[]'))<>'array' then raise exception 'Invalid ledger list';end if;
  if coalesce(prior->section,'[]')=coalesce(new.payload->section,'[]') then continue;end if;
  if exists(select 1 from jsonb_array_elements(new.payload->section) e group by e->>'id'
    having count(*)>1 or e->>'id' is null) then raise exception 'Duplicate or missing record ID';end if;
  for row_value,previous in
   select n.value,o.value from jsonb_array_elements(coalesce(new.payload->section,'[]')) n
    full join jsonb_array_elements(coalesce(prior->section,'[]')) o on o.value->>'id'=n.value->>'id'
    where n.value is distinct from o.value
  loop
   if row_value is not null and coalesce((row_value->>'id') !~ '^[a-zA-Z0-9_-]{1,80}$',true) then raise exception 'Invalid record ID';end if;
   feature=case section when 'entries' then coalesce(row_value,previous)->>'type' when 'loans' then 'loan' when 'people' then 'borrow' else 'wallet' end;
   if feature not in ('expense','borrow','repay','loan','wallet') or feature is null then raise exception 'Unknown ledger type';end if;
   if section='entries' and row_value is not null and previous is not null and row_value->>'type' is distinct from previous->>'type' then raise exception 'Record type cannot change';end if;
   if auth.uid()=who and not vk.allowed(who,feature) then raise insufficient_privilege using message='Module is disabled';end if;
   if section='entries' and row_value is not null then
    if coalesce((row_value->>'amount') !~ '^[0-9]{1,14}([.][0-9]{1,2})?$',true) or (row_value->>'amount')::numeric<=0 then raise exception 'Invalid transaction amount';end if;
    if coalesce((row_value->>'date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$',true) then raise exception 'Invalid date';end if;
    perform (row_value->>'date')::date;
   end if;
  end loop;
 end loop;
 cap=(vk.rules(who)->>'transactions')::bigint;
 if cap is not null and jsonb_array_length(coalesce(new.payload->'entries','[]'))>jsonb_array_length(coalesce(prior->'entries','[]')) then
  perform pg_advisory_xact_lock(hashtextextended(who::text,83));
  select coalesce(sum(n),0) into count_records from (
    select jsonb_array_length(coalesce(d.payload->'entries','[]')) n from public.diary_backups d where d.user_id=who and scope<>who
    union all select jsonb_array_length(coalesce(d.payload->'entries','[]')) from public.vk_wedding_diaries d where d.user_id=who and d.wedding_id<>scope
  ) d;
  if count_records+jsonb_array_length(new.payload->'entries')>cap then raise exception 'Transaction limit reached';end if;
 end if;
 if tg_op='UPDATE' and old.payload is distinct from new.payload then
  insert into vk.snapshots(owner,wedding_id,payload,stamp,source) values(who,scope,old.payload,old.saved_at,'before change');
  new.saved_at=greatest(clock_timestamp(),old.saved_at+interval '1 microsecond',new.saved_at);
 end if;
 return new;
end $$;
create trigger vk_snapshot before insert or update on public.diary_backups for each row execute function vk.guard_diary();
create trigger vk_snapshot before insert or update on public.vk_wedding_diaries for each row execute function vk.guard_diary();

-- This guard also covers older APKs that call the former cross-account RPC.
revoke execute on function vivah_internal.console(text,uuid,text,integer,timestamptz) from public,anon,authenticated;
create function vk.legacy_console(action text,target uuid,term text,page_no integer,stamp timestamptz) returns jsonb
 language plpgsql security definer set search_path='' as $$
begin
 if action='access' then return to_jsonb(coalesce(vk.can('users.read'),false));end if;
 if action='detail' then perform vk.require_perm('finance.read');perform vk.log('legacy.finance.read',target,'Legacy console requested diary',null,null);
 elsif action='review' then perform vk.require_perm('finance.correct');perform vk.log('legacy.finance.review',target,'Legacy review',null,to_jsonb(stamp));
 else perform vk.require_perm('users.read');end if;
 return vivah_internal.console(action,target,term,page_no,stamp);
end $$;
grant execute on function vk.legacy_console(text,uuid,text,integer,timestamptz) to authenticated;
create or replace function public.vivah_console(action text,target uuid default null,term text default '',page_no integer default 0,stamp timestamptz default null)
returns jsonb language sql security invoker set search_path='' as $$select vk.legacy_console(action,target,term,page_no,stamp)$$;
