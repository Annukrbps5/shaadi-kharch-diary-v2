-- Install once, as the database owner, inside install.sql's transaction.
create schema vk;
revoke all on schema vk from public, anon, authenticated;
grant usage on schema vk to authenticated;
alter default privileges in schema vk revoke execute on functions from public;

create table vk.roles (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,40}$'),
  permissions text[] not null
);
insert into vk.roles values
 ('super_admin',array['*']),
 ('admin',array['users.read','finance.read','finance.correct','billing.manage','support.manage','reports.read','config.edit','notify.send','health.read']),
 ('support_admin',array['users.read','support.manage']);
create table vk.staff (
  user_id uuid primary key references auth.users on delete cascade,
  role_code text not null references vk.roles
);
-- Prior console operators keep read access after MFA. No implicit promotion.
insert into vk.roles values ('legacy_reader',array['users.read','finance.read','reports.read']);
insert into vk.staff select user_id,'legacy_reader' from vivah_internal.admins;

create table vk.accounts (
  user_id uuid primary key references auth.users on delete cascade,
  status text not null default 'active' check(status in ('active','inactive','suspended','blocked')),
  profile jsonb not null default '{}' check(jsonb_typeof(profile)='object'),
  overrides jsonb not null default '{}' check(jsonb_typeof(overrides)='object'),
  override_until timestamptz,
  updated_at timestamptz not null default now()
);
create table vk.plans (
  code text primary key check(code ~ '^[a-z][a-z0-9_-]{1,40}$'),
  name text not null check(length(trim(name)) between 1 and 100),
  price_paise bigint not null check(price_paise between 0 and 1000000000000),
  days integer check(days between 1 and 36500),
  rules jsonb not null check(jsonb_typeof(rules)='object'), offered boolean not null default true
);
insert into vk.plans values ('free','Free',0,null,'{}',true),('premium','Premium',0,365,'{}',false),('lifetime','Lifetime',0,null,'{}',false);
create table vk.subscriptions (
  user_id uuid primary key references auth.users on delete cascade, plan text not null references vk.plans,
  valid_from timestamptz not null, valid_until timestamptz, trial boolean not null default false,
  cancelled_at timestamptz, discount_paise bigint not null default 0 check(discount_paise>=0),
  check(valid_until is null or valid_until>valid_from)
);
create table vk.coupons (
 code text primary key check(code ~ '^[A-Z0-9_-]{2,32}$'), discount_paise bigint not null check(discount_paise>0),
 expires_at timestamptz, active boolean not null default true
);
create table vk.invoices (
 id uuid primary key, number bigint generated always as identity unique,
 owner uuid not null references auth.users on delete restrict, plan text not null references vk.plans,
 item text not null, subtotal bigint not null check(subtotal>=0), discount bigint not null check(discount between 0 and subtotal),
 issued_at timestamptz not null default now(), due_at date, currency text not null default 'INR'
);
create index on vk.invoices(owner,issued_at desc);
create table vk.payments (
 id uuid primary key, invoice_id uuid not null references vk.invoices, amount bigint not null check(amount>0),
 kind text not null check(kind in ('payment','refund')), reference text not null check(length(trim(reference)) between 1 and 180),
 created_at timestamptz not null default now(), unique(kind,reference)
);
create index on vk.payments(invoice_id);
create table vk.weddings (
 id uuid primary key, owner uuid not null references auth.users on delete cascade,
 name text not null check(length(trim(name)) between 1 and 100), event_date date,
 created_at timestamptz not null default now(),unique(id,owner)
);
create index on vk.weddings(owner);
-- The default wedding continues to use public.diary_backups. Additional profiles use the same payload format.
create table public.vk_wedding_diaries (
 wedding_id uuid primary key, user_id uuid not null, payload jsonb not null check(jsonb_typeof(payload)='object'),
 saved_at timestamptz not null default now(),foreign key(wedding_id,user_id) references vk.weddings(id,owner) on delete cascade,
 check(wedding_id<>user_id)
);
create index on public.vk_wedding_diaries(user_id);
create table vk.gifts (
 id uuid primary key, owner uuid not null references auth.users on delete cascade, wedding_id uuid not null,
 guest text not null check(length(trim(guest)) between 1 and 120), direction text not null check(direction in ('received','given')),
 amount bigint not null check(amount between 0 and 1000000000000), item text not null default '' check(length(item)<=400),
 event_date date not null, voided boolean not null default false, created_at timestamptz not null default now(),
 check(amount>0 or length(trim(item))>0)
);
create index on vk.gifts(owner,wedding_id,event_date);
create table vk.versions (
 id bigint generated always as identity primary key, settings jsonb not null check(jsonb_typeof(settings)='object'),
 previous bigint references vk.versions, created_by uuid, created_at timestamptz not null default now()
);
create table vk.config (
 singleton boolean primary key default true check(singleton),
 live bigint not null references vk.versions, draft jsonb not null, draft_revision bigint not null default 1
);
with v as (insert into vk.versions(settings) values ('{"brand":"Vivah Khata","accent":"#782944","defaultTheme":"system","registration":true,"maintenance":false,"modules":{},"rules":{},"categories":[],"paymentMethods":[],"navigation":{},"labels":{},"banner":"","terms":"","privacy":"","faq":"","support":"","templates":{}}') returning *)
insert into vk.config(live,draft) select id,settings from v;
create table vk.tickets (
 id uuid primary key, owner uuid not null references auth.users on delete cascade, kind text not null check(kind in ('support','complaint','bug','feature','deletion','recovery')),
 subject text not null check(length(trim(subject)) between 1 and 180),priority text not null check(priority in ('normal','high','urgent')),
 status text not null default 'pending' check(status in ('pending','resolved')), updated_at timestamptz not null default now()
);
create index on vk.tickets(owner,updated_at desc);
create table vk.replies (
 id uuid primary key,ticket_id uuid not null references vk.tickets on delete cascade,
 author uuid references auth.users on delete set null, staff boolean not null, body text not null check(length(trim(body)) between 1 and 5000),
 created_at timestamptz not null default now()
);
create index on vk.replies(ticket_id,created_at);
create table vk.messages (
 id uuid primary key, audience text not null check(audience in ('user','plan','all')),target uuid references auth.users on delete cascade,
 plan text references vk.plans, kind text not null, title text not null check(length(trim(title)) between 1 and 150),
 body text not null check(length(trim(body)) between 1 and 4000), due_at timestamptz not null default now(), created_at timestamptz not null default now(),
 check((audience='user')=(target is not null) and (audience='plan')=(plan is not null))
);
create index on vk.messages(due_at);
create table vk.receipts (
 message_id uuid references vk.messages on delete cascade, owner uuid references auth.users on delete cascade,read_at timestamptz not null default now(),primary key(message_id,owner)
);
create table vk.audit (
 id bigint generated always as identity primary key, actor uuid, subject uuid, action text not null, reason text not null,
 before_value jsonb, after_value jsonb, at timestamptz not null default clock_timestamp()
);
create index on vk.audit(subject,at desc);
create table vk.snapshots (
 id bigint generated always as identity primary key, owner uuid not null references auth.users on delete cascade, wedding_id uuid not null,
 payload jsonb not null, stamp timestamptz not null, source text not null, created_at timestamptz not null default now()
);
create index on vk.snapshots(owner,wedding_id,created_at desc);
create table vk.voids (
 owner uuid not null references auth.users on delete cascade, wedding_id uuid not null, entry_id text not null, record jsonb not null,
 primary key(owner,wedding_id,entry_id)
);
create table vk.activity (
 owner uuid not null references auth.users on delete cascade, day date not null, feature text not null, uses integer not null default 1,
 primary key(owner,day,feature)
);
create table vk.session_blocks (
 session_id uuid primary key, owner uuid not null references auth.users on delete cascade, at timestamptz not null default now()
);
revoke all on all tables in schema vk from public,anon,authenticated;
revoke all on all sequences in schema vk from public,anon,authenticated;

create table vk.devices (
 owner uuid not null references auth.users on delete cascade, installation uuid not null, label text not null check(length(label) between 1 and 120),
 last_seen timestamptz not null default now(), primary key(owner,installation)
);
create table vk.bindings (
 session_id uuid primary key, owner uuid not null, installation uuid not null,foreign key(owner,installation) references vk.devices on delete cascade
);
create table vk.jobs (
 job text primary key, last_started timestamptz, last_success timestamptz, error text, affected integer
);
create table vk.requests (
 actor uuid not null references auth.users on delete cascade, id uuid not null, action text not null, arguments jsonb not null,
 result jsonb not null, primary key(actor,id)
);

create table vk.identity_jobs (
 id uuid primary key, actor uuid not null, target uuid, operation text not null,
 requested jsonb not null, reason text not null, before_value jsonb, completed_at timestamptz,outcome text,created_at timestamptz not null default now()
);
-- The deployed login mapping exists in production; new isolated environments need it too.
create table if not exists public.vivah_mobile_login_map(phone text primary key,email text not null,created_at timestamptz default now());
alter table public.vivah_mobile_login_map enable row level security;
revoke all on public.vivah_mobile_login_map from public,anon,authenticated;
grant select on public.vivah_mobile_login_map to service_role;
