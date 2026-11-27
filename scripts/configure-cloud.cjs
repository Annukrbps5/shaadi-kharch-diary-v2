const fs = require('node:fs');
const path = require('node:path');
const url = process.env.SUPABASE_URL || "https://zxezscpssakxvdhzrphe.supabase.co";
const key = process.env.SUPABASE_PUBLISHABLE_KEY || "sb_publishable_skcHtpPya2apLIqKRg1aHg_UuH6R-W9";
if ((url || key) && (!/^https:\/\/[a-z0-9-]+\.supabase\.co\/?$/i.test(url) || !/^sb_publishable_[a-z0-9_-]+$/i.test(key))) {
  throw new Error('Set SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY to the project URL and publishable key.');
}
const web = path.join(__dirname, '../web');
const apkDownload = process.env.VERCEL === '1';
if (apkDownload) fs.copyFileSync(path.join(__dirname, '../download/shaadi-kharch-diary.apk'), path.join(web, 'shaadi-kharch-diary.apk'));
fs.writeFileSync(path.join(web, 'cloud-config.js'),
  'window.DIARY_CLOUD = ' + JSON.stringify({ url, publishableKey: key, apkDownload }) + ';\n');
