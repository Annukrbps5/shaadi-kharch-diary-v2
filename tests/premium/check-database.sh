#!/usr/bin/env bash
set -euo pipefail
test "$PGHOST" = '127.0.0.1'
createdb vivah_isolated
export PGDATABASE=vivah_isolated
psql -Xv ON_ERROR_STOP=1 -f tests/premium/fixture.sql
for migration in supabase/migrations/*.sql; do psql -Xv ON_ERROR_STOP=1 -f "$migration"; done
psql -Xv ON_ERROR_STOP=1 <<'SQL'
insert into public.diary_backups(user_id,payload) values('00000000-0000-4000-8000-000000000001','{"people":[],"loans":[],"entries":[{"id":"expense1","type":"expense","amount":125,"date":"2026-12-01","note":"legacy"}],"budget":1000}');
SQL
psql -Xv ON_ERROR_STOP=1 -f supabase/upgrade/install.sql
psql -Xv ON_ERROR_STOP=1 -f tests/premium/regression.sql
dbcontainer=$(docker ps -q --filter ancestor=postgres:17-alpine)
test -n "$dbcontainer"
docker exec "$dbcontainer" pg_dump -U postgres -Fc vivah_isolated > "$RUNNER_TEMP/vivah.dump"
createdb vivah_recovery
docker exec -i "$dbcontainer" pg_restore -U postgres --exit-on-error -d vivah_recovery < "$RUNNER_TEMP/vivah.dump"
for db in vivah_isolated vivah_recovery; do
 PGDATABASE=$db psql -XAt -v ON_ERROR_STOP=1 > "$RUNNER_TEMP/$db.check" <<'SQL'
select md5(string_agg(md5(payload::text),',' order by user_id)) from public.diary_backups;
select md5(string_agg(to_jsonb(a)::text,',' order by id)) from vk.audit a;
select md5(string_agg(to_jsonb(s)::text,',' order by id)) from vk.snapshots s;
select md5(string_agg(to_jsonb(p)::text,',' order by id)) from vk.payments p;
select md5(string_agg(to_jsonb(g)::text,',' order by id)) from vk.gifts g;
select md5(string_agg(to_jsonb(d)::text,',' order by wedding_id)) from public.vk_wedding_diaries d;
select md5(string_agg(to_jsonb(t)::text,',' order by id)) from vk.tickets t;
select md5(string_agg(to_jsonb(i)::text,',' order by id)) from vk.invoices i;
select md5(string_agg(to_jsonb(u)::text,',' order by id)) from auth.users u;
SQL
done
diff "$RUNNER_TEMP/vivah_isolated.check" "$RUNNER_TEMP/vivah_recovery.check"
echo "Isolated migration, authorization, accounting and restore checks passed."
