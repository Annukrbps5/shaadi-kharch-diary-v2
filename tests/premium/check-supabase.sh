#!/usr/bin/env bash
set -euo pipefail
root=$PWD
scratch=$(mktemp -d)
cd "$scratch"
supabase init >/dev/null
sed -i '/^\[auth.mfa.totp\]/,/^\[/ {s/^enroll_enabled = false/enroll_enabled = true/;s/^verify_enabled = false/verify_enabled = true/;}' supabase/config.toml
mkdir -p supabase/migrations
cp "$root"/supabase/migrations/*.sql supabase/migrations/
supabase migration new premium_platform >/dev/null
migration=$(find supabase/migrations -name '*_premium_platform.sql')
cat "$root"/supabase/upgrade/{schema,access,finance,operations,services,admin}.sql > "$migration"
cp -R "$root/supabase/functions" supabase/
cat >> supabase/config.toml <<'TOML'

[functions.vivah-admin-identity]
verify_jwt = false
[functions.vivah-mobile-login]
verify_jwt = false
TOML
supabase start --help >/dev/null
supabase start -x studio,logflare,vector,imgproxy,supavisor,realtime > "$scratch/start.log" || { docker ps --format '{{.Names}} {{.Status}}'; exit 1; }
supabase status --output env > "$scratch/keys.env"
# Local stack secrets stay on this runner. They never enter job outputs or artifacts.
set -a
source "$scratch/keys.env"
set +a
export VIVAH_LOCAL_TEST=1 VIVAH_TEST_SUPABASE_URL="$API_URL" VIVAH_TEST_PUBLISHABLE_KEY="${PUBLISHABLE_KEY:-$ANON_KEY}"
cd "$root"
node scripts/configure-cloud.cjs
node tests/premium/http-check.cjs

npm install --prefix "$scratch/ui-tests" --no-audit --no-fund --ignore-scripts playwright-core@1.55.0
NODE_PATH="$scratch/ui-tests/node_modules" node tests/premium/browser-check.cjs

export VK_STORAGE_URL="$API_URL" VK_STORAGE_SERVICE_KEY="$SERVICE_ROLE_KEY"
VK_ARCHIVE_KEY=$(openssl rand -base64 32)
export VK_ARCHIVE_KEY VK_RECOVERY_BUCKET=vivah-qa-restored-bills
node -e "fetch(process.env.API_URL+'/storage/v1/bucket',{method:'POST',headers:{apikey:process.env.SERVICE_ROLE_KEY,Authorization:'Bearer '+process.env.SERVICE_ROLE_KEY,'Content-Type':'application/json'},body:JSON.stringify({id:process.env.VK_RECOVERY_BUCKET,name:process.env.VK_RECOVERY_BUCKET,public:false})}).then(r=>{if(!r.ok)process.exitCode=1})"
node scripts/receipt-archive.cjs backup "$scratch/receipt-archive"
node scripts/receipt-archive.cjs verify "$scratch/receipt-archive"
node scripts/receipt-archive.cjs restore "$scratch/receipt-archive"
node scripts/receipt-archive.cjs restore "$scratch/receipt-archive"
