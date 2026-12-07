const fs = require('node:fs');
const path = require('node:path');

const productionOrigin = 'https://hdusqspqxbjnqfttcrba.supabase.co';
const productionKey = 'sb_publishable_vb-ZxZu7KJcgv6Adot5OIg_DSdwRQXL';
const production = process.env.VERCEL_ENV === 'production' ||
  (!process.env.VERCEL && process.env.GITHUB_REF === 'refs/heads/main');
const local = process.env.VIVAH_LOCAL_TEST === '1' && !process.env.VERCEL;
const url = (production ? productionOrigin : process.env.VIVAH_TEST_SUPABASE_URL || '').replace(/\/$/, '');
const publishableKey = production ? productionKey : process.env.VIVAH_TEST_PUBLISHABLE_KEY || '';
if (!production && url && (new URL(url).origin === productionOrigin ||
    !(new URL(url).protocol === 'https:' || (local && new URL(url).hostname === '127.0.0.1')))) {
  throw new Error('Use an isolated Supabase URL for this build');
}
const web = path.join(__dirname, '../web');
const apkDownload = production && process.env.VERCEL === '1';
if (apkDownload) fs.copyFileSync(path.join(__dirname, '../download/shaadi-kharch-diary.apk'), path.join(web, 'shaadi-kharch-diary.apk'));
fs.writeFileSync(path.join(web, 'cloud-config.js'), 'window.DIARY_CLOUD = ' +
  JSON.stringify({url, publishableKey, apkDownload, local, environment: production ? 'production' : 'test'}) + ';\n');
