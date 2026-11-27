const fs = require('node:fs');
const path = require('node:path');
const url = "https://hdusqspqxbjnqfttcrba.supabase.co";
const key = "sb_publishable_vb-ZxZu7KJcgv6Adot5OIg_DSdwRQXL";
const web = path.join(__dirname, '../web');
const apkDownload = process.env.VERCEL === '1';
if (apkDownload) fs.copyFileSync(path.join(__dirname, '../download/shaadi-kharch-diary.apk'), path.join(web, 'shaadi-kharch-diary.apk'));
fs.writeFileSync(path.join(web, 'cloud-config.js'),
  'window.DIARY_CLOUD = ' + JSON.stringify({ url, publishableKey: key, apkDownload }) + ';\n');
