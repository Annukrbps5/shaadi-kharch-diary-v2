create function vk.weddings_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid();w uuid; cap int;result jsonb;
begin
 if op='weddings' then
  select coalesce(jsonb_agg(item order by first desc,created),'[]') into result from (
   select jsonb_build_object('id',who,'name',coalesce((select name from vk.weddings where id=who),'मेरी शादी'),'date',(select event_date from vk.weddings where id=who)) item,true first,now() created
   union all select jsonb_build_object('id',id,'name',name,'date',event_date),false,created_at from vk.weddings where owner=who and id<>who) s;
  return result;
 end if;
 perform vk.own_module('weddings');
 w=(a->>'id')::uuid;
 perform pg_advisory_xact_lock(hashtextextended(who::text,49));
 if w<>who and not exists(select 1 from vk.weddings where id=w and owner=who) then
  cap=(vk.rules(who)->>'weddings_limit')::integer;
  if cap is not null and 1+(select count(*) from vk.weddings where owner=who and id<>who)>=cap then raise exception 'Wedding profile limit reached';end if;
 end if;
 insert into vk.weddings(id,owner,name,event_date) values(w,who,a->>'name',nullif(a->>'date','')::date)
 on conflict(id) do update set name=excluded.name,event_date=excluded.event_date where vk.weddings.owner=who;
 if not found then raise insufficient_privilege;end if;
 return jsonb_build_object('id',w);
end $$;
create function vk.gifts_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid(); w uuid=coalesce((a->>'wedding')::uuid,auth.uid()); gift vk.gifts; result jsonb; existing vk.gifts;
begin
 perform vk.own_module('shagun');
 if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 if op='gifts' then
  select coalesce(jsonb_agg(to_jsonb(s) order by s.event_date desc,s.created_at desc),'[]') into result from
   (select * from vk.gifts where owner=who and wedding_id=w and not voided order by event_date desc,created_at desc limit 100 offset greatest(0,coalesce((a->>'offset')::int,0))) s;
  return result;
 end if;
 insert into vk.gifts(id,owner,wedding_id,guest,direction,amount,item,event_date)
 values((a->>'id')::uuid,who,w,a->>'guest',a->>'direction',(a->>'paise')::bigint,coalesce(a->>'item',''),(a->>'date')::date)
 on conflict(id) do nothing returning * into gift;
 if not found then
  select * into existing from vk.gifts where id=(a->>'id')::uuid and owner=who and wedding_id=w;
  if not found or (existing.guest,existing.direction,existing.amount,existing.item,existing.event_date)
    is distinct from (a->>'guest',a->>'direction',(a->>'paise')::bigint,coalesce(a->>'item',''),(a->>'date')::date) then raise exception 'Conflicting transaction ID';end if;
  return to_jsonb(existing);
 end if;
 return to_jsonb(gift);
end $$;
create function vk.diary(owner_id uuid,w uuid,out payload jsonb,out saved_at timestamptz) language plpgsql stable set search_path='' as $$
begin
 if owner_id=w then select d.payload,d.saved_at into payload,saved_at from public.diary_backups d where d.user_id=owner_id;
 else select d.payload,d.saved_at into payload,saved_at from public.vk_wedding_diaries d where d.user_id=owner_id and d.wedding_id=w;end if;
end $$;
create function vk.change_diary(who uuid,w uuid,body jsonb,stamp timestamptz) returns timestamptz language plpgsql set search_path='' as $$
declare result timestamptz;
begin
 if who=w then update public.diary_backups set payload=body,saved_at=clock_timestamp() where user_id=who and saved_at=stamp returning saved_at into result;
 else update public.vk_wedding_diaries set payload=body,saved_at=clock_timestamp() where user_id=who and wedding_id=w and saved_at=stamp returning saved_at into result;end if;
 if not found then raise exception 'Diary changed. Reload before saving';end if;
 return result;
end $$;
create function vk.correct(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=(a->>'owner')::uuid;w uuid=coalesce((a->>'wedding')::uuid,who); entry_id text=a->>'id'; why text=vk.reason(a->>'reason');
 data jsonb; stamp timestamptz; oldrow jsonb; newrow jsonb; next_entries jsonb; idx int; patch jsonb=coalesce(a->'patch','{}');
begin
 perform vk.require_perm('finance.correct');
 if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 select * into data,stamp from vk.diary(who,w);
 if stamp is null or stamp is distinct from (a->>'stamp')::timestamptz then raise exception 'Diary changed. Reload before saving';end if;
 select value,(n-1)::int into oldrow,idx from jsonb_array_elements(data->'entries') with ordinality t(value,n) where value->>'id'=entry_id;
 if op='restore_entry' then
  if oldrow is not null then raise exception 'Record already present';end if;
  delete from vk.voids where owner=who and wedding_id=w and vk.voids.entry_id=(a->>'id') returning record into newrow;
  if not found then raise exception 'No cancelled record';end if;
  next_entries=(data->'entries')||jsonb_build_array(newrow);
 else
  if oldrow is null then raise exception 'Record not found';end if;
  if oldrow->>'type'<>'expense' or coalesce(oldrow->>'walletPayer','')<>'' or oldrow ?| array['loanId','settlementOf','lastSettlementId'] or
   coalesce((oldrow->>'pendingAmount')::numeric,0)<>0 or exists(select 1 from jsonb_array_elements(data->'entries') e where e->>'settlementOf'=entry_id)
  then raise exception 'Linked transactions require a reconciled correction';end if;
  if op='cancel_entry' then insert into vk.voids values(who,w,entry_id,oldrow);next_entries=(data->'entries')-idx;
  else
   if jsonb_typeof(patch)<>'object' or patch='{}' or (patch-array['amount','note','payee','date'])<>'{}' or
    (patch?'amount' and (jsonb_typeof(patch->'amount')<>'number' or (patch->>'amount')::numeric<=0)) or
    (patch?'note' and jsonb_typeof(patch->'note')<>'string') or (patch?'payee' and jsonb_typeof(patch->'payee')<>'string')
    then raise exception 'Invalid expense correction';end if;
   newrow=oldrow||patch; next_entries=jsonb_set(data->'entries',array[idx::text],newrow);
  end if;
 end if;
 stamp=vk.change_diary(who,w,jsonb_set(data,'{entries}',next_entries),stamp);
 perform vk.log(op,who,why,oldrow,newrow);
 insert into vk.messages(id,audience,target,kind,title,body) values(gen_random_uuid(),'user',who,'correction','हिसाब में प्रशासनिक बदलाव',why);
 return jsonb_build_object('stamp',stamp);
end $$;
create function vk.backups_api(op text,a jsonb) returns jsonb language plpgsql set search_path='' as $$
declare who uuid=auth.uid();w uuid=coalesce((a->>'wedding')::uuid,who);data jsonb;stamp timestamptz;s vk.snapshots;result jsonb;
begin
 perform vk.own_module('backup');
 if not vk.owns_wedding(who,w) then raise insufficient_privilege;end if;
 select * into data,stamp from vk.diary(who,w);
 if op='snapshots' then
  select coalesce(jsonb_agg(to_jsonb(sq) order by id desc),'[]') into result from (select b.id,b.stamp,b.source,b.created_at from vk.snapshots b where b.owner=who and b.wedding_id=w order by b.id desc limit 50) sq;
  return jsonb_build_object('items',result,'stamp',stamp);
 elsif op='backup_now' then
  if data is null then raise exception 'Sync the diary first';end if;
  insert into vk.snapshots(owner,wedding_id,payload,stamp,source) values(who,w,data,stamp,'manual') returning * into s;
  return jsonb_build_object('id',s.id);
 else
  select * into s from vk.snapshots where id=(a->>'id')::bigint and owner=who and wedding_id=w;
  if not found then raise exception 'Snapshot not found';end if;
  if s.checksum is distinct from encode(sha256(convert_to(s.payload::text,'UTF8')),'hex') then raise exception 'Snapshot verification failed';end if;
  stamp=vk.change_diary(who,w,s.payload,(a->>'stamp')::timestamptz);
  perform vk.log(op,who,'Owner restored selected snapshot',jsonb_build_object('stamp',a->>'stamp'),jsonb_build_object('snapshot',s.id,'stamp',stamp));
  return jsonb_build_object('stamp',stamp);
 end if;
end $$;
