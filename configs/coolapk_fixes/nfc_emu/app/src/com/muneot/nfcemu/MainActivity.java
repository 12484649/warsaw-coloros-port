package com.muneot.nfcemu;

import android.app.Activity;
import android.content.res.Configuration;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.Window;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {
    private static final int FLAG_LIGHT_NAV_BAR = 0x00000010;

    private WebView webView;
    private ExecutorService executor;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        executor = Executors.newCachedThreadPool();

        applySystemBars(getResources().getConfiguration());

        webView = new WebView(this);
        webView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        webView.setBackgroundColor(isNightMode(getResources().getConfiguration())
                ? Color.parseColor("#000000")
                : Color.parseColor("#F2F2F7"));

        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(true);
        settings.setBuiltInZoomControls(false);
        settings.setDisplayZoomControls(false);
        settings.setTextZoom(100);

        webView.setWebViewClient(new WebViewClient());
        webView.addJavascriptInterface(new KsuBridge(), "ksu");
        setContentView(webView);
        webView.loadUrl("file:///android_asset/index.html");
    }

    private boolean isNightMode(Configuration config) {
        int mode = config.uiMode & Configuration.UI_MODE_NIGHT_MASK;
        return mode == Configuration.UI_MODE_NIGHT_YES;
    }

    private void applySystemBars(Configuration config) {
        Window window = getWindow();
        if (window == null) {
            return;
        }
        boolean dark = isNightMode(config);
        int bgColor = dark ? Color.parseColor("#000000") : Color.parseColor("#F2F2F7");
        window.setStatusBarColor(bgColor);
        window.setNavigationBarColor(bgColor);

        View decor = window.getDecorView();
        int flags = decor.getSystemUiVisibility();
        if (dark) {
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            if (Build.VERSION.SDK_INT >= 26) {
                flags &= ~FLAG_LIGHT_NAV_BAR;
            }
        } else {
            flags |= View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            if (Build.VERSION.SDK_INT >= 26) {
                flags |= FLAG_LIGHT_NAV_BAR;
            }
        }
        decor.setSystemUiVisibility(flags);
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applySystemBars(newConfig);
        if (webView != null) {
            webView.setBackgroundColor(isNightMode(newConfig)
                    ? Color.parseColor("#000000")
                    : Color.parseColor("#F2F2F7"));
        }
    }

    @Override
    public void onBackPressed() {
        if (webView != null) {
            webView.evaluateJavascript(
                    "(function(){if(window.isSheetOpen&&window.isSheetOpen()){window.closeSheet();return true;}return false;})()",
                    new ValueCallback<String>() {
                        @Override
                        public void onReceiveValue(String value) {
                            if (!"true".equals(value)) {
                                MainActivity.super.onBackPressed();
                            }
                        }
                    }
            );
            return;
        }
        super.onBackPressed();
    }

    @Override
    protected void onDestroy() {
        if (executor != null) {
            executor.shutdownNow();
            executor = null;
        }
        if (webView != null) {
            webView.removeJavascriptInterface("ksu");
            webView.destroy();
            webView = null;
        }
        super.onDestroy();
    }

    private static String readStream(InputStream in) {
        ByteArrayOutputStream bos = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        try {
            int n;
            while ((n = in.read(buf)) != -1) {
                bos.write(buf, 0, n);
            }
            return bos.toString("UTF-8");
        } catch (IOException e) {
            return "";
        } finally {
            try {
                in.close();
            } catch (IOException ignored) {
            }
        }
    }

    private static String jsQuote(String s) {
        if (s == null) {
            return "\"\"";
        }
        StringBuilder sb = new StringBuilder(s.length() + 16);
        sb.append('"');
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '\\':
                    sb.append("\\\\");
                    break;
                case '"':
                    sb.append("\\\"");
                    break;
                case '\n':
                    sb.append("\\n");
                    break;
                case '\r':
                    sb.append("\\r");
                    break;
                case '\t':
                    sb.append("\\t");
                    break;
                case '<':
                    sb.append("\\u003c");
                    break;
                case '>':
                    sb.append("\\u003e");
                    break;
                case '\u2028':
                    sb.append("\\u2028");
                    break;
                case '\u2029':
                    sb.append("\\u2029");
                    break;
                default:
                    if (c < 0x20) {
                        sb.append(String.format("\\u%04x", (int) c));
                    } else {
                        sb.append(c);
                    }
                    break;
            }
        }
        sb.append('"');
        return sb.toString();
    }

    private final class KsuBridge {
        @JavascriptInterface
        public void exec(final String cmd, final String options, final String callbackName) {
            if (callbackName == null || !callbackName.matches("[A-Za-z0-9_]+")) {
                return;
            }
            if (executor == null || executor.isShutdown()) {
                return;
            }
            executor.execute(new Runnable() {
                @Override
                public void run() {
                    int exitCode = 1;
                    final String[] outHolder = new String[]{""};
                    final String[] errHolder = new String[]{""};
                    try {
                        ProcessBuilder pb = new ProcessBuilder("su", "-c", cmd == null ? "" : cmd);
                        final Process proc = pb.start();

                        Thread tOut = new Thread(new Runnable() {
                            @Override
                            public void run() {
                                outHolder[0] = readStream(proc.getInputStream());
                            }
                        });
                        Thread tErr = new Thread(new Runnable() {
                            @Override
                            public void run() {
                                errHolder[0] = readStream(proc.getErrorStream());
                            }
                        });
                        tOut.start();
                        tErr.start();

                        exitCode = proc.waitFor();
                        tOut.join();
                        tErr.join();
                    } catch (IOException e) {
                        exitCode = 13;
                        errHolder[0] = e.getMessage() != null ? e.getMessage() : "Permission denied";
                    } catch (InterruptedException e) {
                        exitCode = 130;
                        errHolder[0] = "Interrupted";
                    }

                    final int finalCode = exitCode;
                    final String js = "if (window[" + jsQuote(callbackName) + "]) {"
                            + "window[" + jsQuote(callbackName) + "]("
                            + finalCode + ","
                            + jsQuote(outHolder[0]) + ","
                            + jsQuote(errHolder[0]) + ");}";

                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            if (webView != null) {
                                webView.evaluateJavascript(js, null);
                            }
                        }
                    });
                }
            });
        }
    }
}
