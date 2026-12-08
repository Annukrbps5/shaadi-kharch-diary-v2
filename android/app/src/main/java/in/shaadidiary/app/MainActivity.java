package in.shaadidiary.app;

import android.Manifest;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.print.PrintManager;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Toast;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Map;

public final class MainActivity extends Activity {
    private static final String HOST = "appassets.androidplatform.net";
    private static final String HOME = "https://" + HOST + "/index.html";
    private static final Map<String, String> ASSETS = Map.ofEntries(
        Map.entry("/index.html", "text/html"),
        Map.entry("/account.html", "text/html"),
        Map.entry("/admin.html", "text/html"),
        Map.entry("/pro.css", "text/css"),
        Map.entry("/premium.css", "text/css"),
        Map.entry("/wedding-diary.webp", "image/webp"),
        Map.entry("/vivah-logo.png", "image/png"),
        Map.entry("/cloud.js", "application/javascript"),
        Map.entry("/cloud-config.js", "application/javascript"),
        Map.entry("/platform.js", "application/javascript"),
        Map.entry("/portal.js", "application/javascript"),
        Map.entry("/account.js", "application/javascript"),
        Map.entry("/admin.js", "application/javascript"),
        Map.entry("/diary-preferences.js", "application/javascript"),
        Map.entry("/workbook.js", "application/javascript")
    );
    private static final int OPEN = 10;
    private static final int SAVE = 11;
    private static final int NOTIFY = 12;
    private WebView web;
    private ValueCallback<Uri[]> filePicker;
    private byte[] pendingExport;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setStatusBarColor(0xff531b30);
        getWindow().setNavigationBarColor(0xff531b30);
        web = new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);
        web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setAllowFileAccess(false);
        web.getSettings().setAllowContentAccess(false);
        web.addJavascriptInterface(new DiaryBridge(), "DiaryAndroid");
        web.setWebViewClient(new WebViewClient() {
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (!HOST.equals(uri.getHost()) || !"https".equals(uri.getScheme())) return null;
                String file = uri.getPath();
                try {
                    if (file != null && ASSETS.containsKey(file)) {
                        return new WebResourceResponse(ASSETS.get(file), (file.endsWith(".webp") || file.endsWith(".png")) ? null : "UTF-8", 200, "OK",
                            Map.of("Content-Security-Policy", "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; connect-src https://*.supabase.co; object-src 'none'; frame-src 'none'; base-uri 'none'"),
                            getAssets().open(file.substring(1)));
                    }
                } catch (IOException ignored) {}
                return new WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", Map.of(), null);
            }

            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (request.isForMainFrame() && "https".equals(uri.getScheme()) && HOST.equals(uri.getHost()) &&
                    uri.getPort() == -1 && "text/html".equals(ASSETS.get(uri.getPath()))) return false;
                if (request.isForMainFrame() && "https".equals(uri.getScheme()) && "wa.me".equals(uri.getHost())) {
                    try { startActivity(new Intent(Intent.ACTION_VIEW, uri)); }
                    catch (android.content.ActivityNotFoundException ignored) { toast("WhatsApp लिंक नहीं खुला।"); }
                }
                if (request.isForMainFrame() && "tel".equals(uri.getScheme()) &&
                    uri.getSchemeSpecificPart().matches("\\+?[0-9]{5,15}")) {
                    try { startActivity(new Intent(Intent.ACTION_DIAL, uri)); }
                    catch (android.content.ActivityNotFoundException ignored) { toast("कॉल ऐप उपलब्ध नहीं है।"); }
                }
                return true;
            }
        });
        web.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (filePicker != null) filePicker.onReceiveValue(null);
                filePicker = callback;
                Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
                String[] types = params.getAcceptTypes();
                if (types.length > 0 && !types[0].isEmpty()) {
                    intent.putExtra(Intent.EXTRA_MIME_TYPES, types);
                }
                intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE);
                startActivityForResult(intent, OPEN);
                return true;
            }
        });
        setContentView(web);
        web.loadUrl(HOME);
    }

    @Override protected void onResume() {
        super.onResume();
        if (web != null) web.evaluateJavascript("window.scheduleDiarySync?.(0)", null);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == OPEN && filePicker != null) {
            if (result == RESULT_OK && data != null && data.getClipData() != null) {
                android.content.ClipData items = data.getClipData();
                Uri[] images = new Uri[items.getItemCount()];
                for (int i = 0; i < images.length; i++) images[i] = items.getItemAt(i).getUri();
                filePicker.onReceiveValue(images);
            } else {
                filePicker.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result, data));
            }
            filePicker = null;
        }
        if (request == SAVE) {
            byte[] content = pendingExport;
            pendingExport = null;
            if (result != RESULT_OK || data == null || content == null) return;
            try (OutputStream stream = getContentResolver().openOutputStream(data.getData(), "wt")) {
                if (stream == null) throw new IOException("No output stream");
                stream.write(content);
                toast("फाइल सेव हो गई।");
            } catch (IOException | SecurityException error) {
                toast("फाइल सेव नहीं हुई।");
            }
        }
    }

    private void toast(String value) { Toast.makeText(this, value, Toast.LENGTH_SHORT).show(); }

    public final class DiaryBridge {
        @JavascriptInterface public void saveDocument(String name, String type, String contents) {
            if (!name.matches("shaadi-[a-z-]+\\.(csv|json)") || !type.matches("text/csv|application/json")) return;
            openSave(name, type, contents.getBytes(StandardCharsets.UTF_8));
        }

        @JavascriptInterface public void saveWorkbook(String base64) {
            try {
                openSave("shaadi-wedding-ledger.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    android.util.Base64.decode(base64, android.util.Base64.DEFAULT));
            } catch (IllegalArgumentException error) { runOnUiThread(() -> toast("Excel फाइल सेव नहीं हुई।")); }
        }

        @JavascriptInterface public void shareSummary(String message) {
            if (message == null || message.length() > 4000) return;
            runOnUiThread(() -> startActivity(Intent.createChooser(new Intent(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, message), "Vivah Khata")));
        }

        @JavascriptInterface public void savePdf(String base64) {
            try { openSave("vivah-document.pdf", "application/pdf", android.util.Base64.decode(base64, android.util.Base64.DEFAULT)); }
            catch (IllegalArgumentException error) { runOnUiThread(() -> toast("PDF सेव नहीं हुई।")); }
        }

        private void openSave(String name, String type, byte[] contents) {
            runOnUiThread(() -> {
                if (pendingExport != null) return;
                pendingExport = contents;
                Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(type).putExtra(Intent.EXTRA_TITLE, name);
                startActivityForResult(intent, SAVE);
            });
        }

        @JavascriptInterface public void printReport() {
            runOnUiThread(() -> getSystemService(PrintManager.class).print("Vivah Khata",
                web.createPrintDocumentAdapter("Vivah Khata"), null));
        }

        @JavascriptInterface public boolean notificationsEnabled() {
            return getSystemService(NotificationManager.class).areNotificationsEnabled();
        }

        @JavascriptInterface public void requestNotifications() {
            runOnUiThread(() -> {
                if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, NOTIFY);
                } else {
                    web.evaluateJavascript("renderLoans();checkEmiReminders()", null);
                }
            });
        }

        @JavascriptInterface public void notify(String title, String body) {
            runOnUiThread(() -> {
                if (!notificationsEnabled()) return;
                NotificationManager manager = getSystemService(NotificationManager.class);
                manager.createNotificationChannel(new NotificationChannel("diary_reminders", "डायरी रिमाइंडर", NotificationManager.IMPORTANCE_DEFAULT));
                manager.notify(title.hashCode() ^ body.hashCode(), new Notification.Builder(MainActivity.this, "diary_reminders")
                    .setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle(title).setContentText(body)
                    .setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(true).build());
            });
        }
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(request, permissions, results);
        if (request == NOTIFY) web.evaluateJavascript("renderLoans();checkEmiReminders()", null);
    }
}
