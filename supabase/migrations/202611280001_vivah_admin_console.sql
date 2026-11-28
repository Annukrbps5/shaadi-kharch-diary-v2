create schema if not exists vivah_internal;
revoke all on schema vivah_internal from public,anon,authenticated;
grant usage on schema vivah_internal to authenticated;
create table vivah_internal.admins(user_id uuid primary key references auth.users on delete cascade);
create table vivah_internal.reviews(user_id uuid primary key references auth.users on delete cascade, snapshot_at timestamptz not null, reviewer uuid references auth.users on delete set null);
revoke all on all tables in schema vivah_internal from public,anon,authenticated;
create function vivah_internal.console(action text, target uuid, term text, page_no integer, stamp timestamptz)
returns jsonb language plpgsql security definer set search_path='' as $$
declare allowed boolean; result jsonb;
begin
 select exists(select 1 from vivah_internal.admins a where a.user_id=auth.uid()) into allowed;
 if action='access' then return to_jsonb(allowed); end if;
 if not allowed then raise insufficient_privilege; end if;
 if action='list' then
 select coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) into result from (
 select u.id, u.raw_user_meta_data->>'full_name' as name,
 case when u.email like 'number-%@mobile.shaadi-kharch-diary-three.vercel.app' then '+'||split_part(substr(u.email,8),'@',1) else u.email end as contact,
 d.saved_at,coalesce(r.snapshot_at=d.saved_at,false) as reviewed
 from auth.users u left join public.diary_backups d on d.user_id=u.id left join vivah_internal.reviews r on r.user_id=u.id
 where strpos(lower(coalesce(u.raw_user_meta_data->>'full_name','')||' '||coalesce(u.email,'')),lower(left(coalesce(term,''),100)))>0
 order by u.created_at desc,u.id limit 26 offset (25::bigint*greatest(0,page_no))) s;
 return result;
 elsif action='detail' then
 select jsonb_build_object('payload',d.payload,'saved_at',d.saved_at) into result from public.diary_backups d where d.user_id=target; return result;
 elsif action='review' then
 if not exists(select 1 from public.diary_backups where user_id=target and saved_at=stamp) then raise exception 'Refresh before reviewing'; end if;
 insert into vivah_internal.reviews values(target,stamp,auth.uid()) on conflict(user_id) do update set snapshot_at=excluded.snapshot_at,reviewer=excluded.reviewer;
 return 'true'::jsonb;
 end if;
 raise exception 'Unknown action';
end $$;
create function public.vivah_console(action text,target uuid default null,term text default '',page_no integer default 0,stamp timestamptz default null)
returns jsonb language sql security invoker set search_path='' as $$ select vivah_internal.console(action,target,term,page_no,stamp) $$;
revoke all on function vivah_internal.console(text,uuid,text,integer,timestamptz), public.vivah_console(text,uuid,text,integer,timestamptz) from public,anon,authenticated;
grant execute on function vivah_internal.console(text,uuid,text,integer,timestamptz), public.vivah_console(text,uuid,text,integer,timestamptz) to authenticated;