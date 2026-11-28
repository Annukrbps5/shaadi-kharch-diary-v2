CREATE OR REPLACE FUNCTION vivah_internal.console(action text, target uuid, term text, page_no integer, stamp timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare allowed boolean; result jsonb;
begin
 select exists(select 1 from vivah_internal.admins a where a.user_id=auth.uid()) into allowed;
 if action='access' then return to_jsonb(allowed); end if;
 if not allowed then raise insufficient_privilege; end if;
 if action='overview' then
 select jsonb_build_object('accounts',count(*),'synced',count(d.user_id),'pending',count(*) filter(where d.user_id is not null and r.snapshot_at is distinct from d.saved_at),'empty',count(*) filter(where d.user_id is null))
 into result from auth.users u left join public.diary_backups d on d.user_id=u.id left join vivah_internal.reviews r on r.user_id=u.id;
 return result;
 elsif action in ('list','pending','reviewed','empty') then
 select coalesce(jsonb_agg(to_jsonb(s)),'[]'::jsonb) into result from (
 select u.id, u.raw_user_meta_data->>'full_name' as name,
 case when u.email like 'number-%@mobile.shaadi-kharch-diary-three.vercel.app' then '+'||split_part(substr(u.email,8),'@',1) else u.email end as contact,
 d.saved_at,coalesce(r.snapshot_at=d.saved_at,false) as reviewed
 from auth.users u left join public.diary_backups d on d.user_id=u.id left join vivah_internal.reviews r on r.user_id=u.id
 where (action='list' or (action='empty' and d.user_id is null) or (action='pending' and d.user_id is not null and r.snapshot_at is distinct from d.saved_at) or (action='reviewed' and r.snapshot_at=d.saved_at))
 and strpos(lower(coalesce(u.raw_user_meta_data->>'full_name','')||' '||coalesce(u.email,'')),lower(left(coalesce(term,''),100)))>0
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
end $function$
