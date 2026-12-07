-- Disposable CI database only. These schemas stand in for GoTrue and Storage.
create role service_role bypassrls;create role anon;create role authenticated;
create schema auth;create schema storage;
create table auth.users(id uuid primary key,email text,phone text,raw_user_meta_data jsonb default '{}',created_at timestamptz default now(),last_sign_in_at timestamptz,banned_until timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid references auth.users,created_at timestamptz default now(),not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
create function auth.uid() returns uuid language sql stable as $$select (auth.jwt()->>'sub')::uuid$$;
grant usage on schema auth,storage to anon,authenticated;
create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
create table storage.objects(id uuid primary key,bucket_id text,name text,metadata jsonb,unique(bucket_id,name));
alter table storage.objects enable row level security;
create function storage.foldername(name text) returns text[] language sql immutable as $$select string_to_array(name,'/')$$;
insert into auth.users(id,email) values('00000000-0000-4000-8000-000000000001','owner@fixture.invalid'),('00000000-0000-4000-8000-000000000002','staff@fixture.invalid'),('00000000-0000-4000-8000-000000000003','support@fixture.invalid');
insert into auth.sessions(id,user_id) select replace(id::text,'00000000-','10000000-')::uuid,id from auth.users;
