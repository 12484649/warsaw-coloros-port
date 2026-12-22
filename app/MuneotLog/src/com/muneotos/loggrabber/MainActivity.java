package com.muneotos.loggrabber;

import android.Manifest;
import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileWriter;
import java.io.InputStreamReader;
import java.lang.reflect.Method;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Pattern;

public class MainActivity extends Activity {

    private static final String EXPORT_ROOT = "/sdcard";
    private static final String ADB_GRANT_CMD = "adb shell pm grant com.muneotos.loggrabber android.permission.READ_LOGS";
    private static final int REQ_STORAGE = 1001;

    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private TextView statusBadge;
    private TextView permHintView;
    private TextView lastPathView;
    private TextView previewView;
    private EditText filterInput;
    private Button btnPermStorage;
    private Button btnCopyAdb;
    private Button btnFull;
    private Button btnErr;
    private Button btnRecord;
    private Button btnClear;
    private Button btnCopy;

    private volatile boolean hasRoot = false;
    private volatile boolean hasReadLogs = false;
    private volatile boolean hasStorageAccess = false;
    private volatile boolean isRecording = false;
    private volatile String currentRecordFile = "";
    private volatile String lastExportFile = "";
    private volatile Process localRecProcess = null;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(buildUi());
        refreshPermissionsAsync();
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshPermissionsAsync();
    }

    private View buildUi() {
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.parseColor("#111318"));
        scroll.setFillViewport(true);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(16);
        root.setPadding(pad, dp(42), pad, dp(28));
        scroll.addView(root, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        TextView title = new TextView(this);
        title.setText("MuneotOS 系统日志工具");
        title.setTextColor(Color.WHITE);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(title);

        TextView subtitle = new TextView(this);
        subtitle.setText("免 Root / Root 双模式 · 直出内部存储根目录 (/sdcard/)");
        subtitle.setTextColor(Color.parseColor("#9AA4B2"));
        subtitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        subtitle.setPadding(0, dp(4), 0, dp(12));
        root.addView(subtitle);

        // Status Card
        LinearLayout statusCard = makeCard();
        statusBadge = new TextView(this);
        statusBadge.setText("正在检测权限与运行模式...");
        statusBadge.setTextColor(Color.parseColor("#FBBF24"));
        statusBadge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        statusBadge.setTypeface(Typeface.DEFAULT_BOLD);
        statusCard.addView(statusBadge);

        permHintView = new TextView(this);
        permHintView.setText("");
        permHintView.setTextColor(Color.parseColor("#9AA4B2"));
        permHintView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        permHintView.setPadding(0, dp(6), 0, 0);
        statusCard.addView(permHintView);

        // Quick permission buttons row
        LinearLayout permRow = new LinearLayout(this);
        permRow.setOrientation(LinearLayout.HORIZONTAL);
        btnPermStorage = makeButton("开启根目录权限", "#2563EB", Color.WHITE);
        btnPermStorage.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        btnPermStorage.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                requestStoragePermission();
            }
        });
        LinearLayout.LayoutParams pp1 = new LinearLayout.LayoutParams(0, dp(38), 1f);
        pp1.rightMargin = dp(5);
        permRow.addView(btnPermStorage, pp1);

        btnCopyAdb = makeButton("复制免Root授权命令", "#374151", Color.parseColor("#93C5FD"));
        btnCopyAdb.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        btnCopyAdb.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                copyText("adb_grant", ADB_GRANT_CMD, "已复制 ADB 授权命令（只需执行一次，重启不失效）");
            }
        });
        LinearLayout.LayoutParams pp2 = new LinearLayout.LayoutParams(0, dp(38), 1f);
        pp2.leftMargin = dp(5);
        permRow.addView(btnCopyAdb, pp2);

        LinearLayout.LayoutParams prp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        prp.topMargin = dp(8);
        statusCard.addView(permRow, prp);

        lastPathView = new TextView(this);
        lastPathView.setText("尚未导出日志");
        lastPathView.setTextColor(Color.parseColor("#CBD5E1"));
        lastPathView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        lastPathView.setPadding(0, dp(8), 0, 0);
        statusCard.addView(lastPathView);
        root.addView(statusCard, cardParams());

        // Filter Card
        LinearLayout filterCard = makeCard();
        TextView filterLabel = new TextView(this);
        filterLabel.setText("可选关键字过滤（留空=不过滤，支持正则，如 OplusFan|avc|Audio）");
        filterLabel.setTextColor(Color.parseColor("#9AA4B2"));
        filterLabel.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        filterCard.addView(filterLabel);

        filterInput = new EditText(this);
        filterInput.setHint("例如: OplusFan|avc|Fatal");
        filterInput.setHintTextColor(Color.parseColor("#64748B"));
        filterInput.setTextColor(Color.WHITE);
        filterInput.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        filterInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        filterInput.setSingleLine(true);
        filterInput.setPadding(dp(12), dp(10), dp(12), dp(10));
        GradientDrawable inputBg = new GradientDrawable();
        inputBg.setColor(Color.parseColor("#111318"));
        inputBg.setCornerRadius(dp(10));
        inputBg.setStroke(dp(1), Color.parseColor("#2D3748"));
        filterInput.setBackground(inputBg);
        LinearLayout.LayoutParams ip = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        ip.topMargin = dp(8);
        filterCard.addView(filterInput, ip);
        root.addView(filterCard, cardParams());

        // Action Buttons
        btnFull = makeButton("一键导出完整日志 (Logcat + AVC / Root含Dmesg)", "#1A73E8", Color.WHITE);
        btnFull.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                exportSnapshot(true);
            }
        });
        root.addView(btnFull, btnParams());

        btnErr = makeButton("快速导出报错与 AVC 精简日志 (Crash / E / AVC)", "#0F766E", Color.WHITE);
        btnErr.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                exportSnapshot(false);
            }
        });
        root.addView(btnErr, btnParams());

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        btnRecord = makeButton("开始实时录制", "#B45309", Color.WHITE);
        btnRecord.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                toggleRecording();
            }
        });
        LinearLayout.LayoutParams rp1 = new LinearLayout.LayoutParams(0, dp(48), 1f);
        rp1.rightMargin = dp(6);
        row.addView(btnRecord, rp1);

        btnClear = makeButton("清空日志缓冲", "#374151", Color.WHITE);
        btnClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                clearBuffers();
            }
        });
        LinearLayout.LayoutParams rp2 = new LinearLayout.LayoutParams(0, dp(48), 1f);
        rp2.leftMargin = dp(6);
        row.addView(btnClear, rp2);

        LinearLayout.LayoutParams rowP = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowP.topMargin = dp(10);
        root.addView(row, rowP);

        btnCopy = makeButton("复制最近导出路径", "#1F2937", Color.parseColor("#93C5FD"));
        btnCopy.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (lastExportFile == null || lastExportFile.isEmpty()) {
                    toast("还没有导出过文件");
                } else {
                    copyText("log_path", lastExportFile, "已复制: " + lastExportFile);
                }
            }
        });
        root.addView(btnCopy, btnParams());

        LinearLayout prevCard = makeCard();
        TextView prevTitle = new TextView(this);
        prevTitle.setText("输出状态 / 尾部预览");
        prevTitle.setTextColor(Color.parseColor("#9AA4B2"));
        prevTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        prevCard.addView(prevTitle);

        previewView = new TextView(this);
        previewView.setText("免 Root 也可直接导出系统日志（首次建议点上方「开启根目录权限」）。");
        previewView.setTextColor(Color.parseColor("#E2E8F0"));
        previewView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        previewView.setTypeface(Typeface.MONOSPACE);
        previewView.setPadding(0, dp(8), 0, 0);
        previewView.setTextIsSelectable(true);
        prevCard.addView(previewView);
        root.addView(prevCard, cardParams());

        return scroll;
    }

    private boolean checkAllFilesManager() {
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                Method m = Environment.class.getMethod("isExternalStorageManager");
                Object r = m.invoke(null);
                if (r instanceof Boolean) {
                    return (Boolean) r;
                }
            } catch (Throwable ignored) {
            }
        }
        return checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED;
    }

    private void requestStoragePermission() {
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                Intent i = new Intent("android.settings.MANAGE_APP_ALL_FILES_ACCESS_PERMISSION");
                i.setData(Uri.parse("package:" + getPackageName()));
                startActivity(i);
                toast("请开启「允许管理所有文件」后返回");
                return;
            } catch (Throwable ignored) {
                try {
                    Intent i2 = new Intent("android.settings.MANAGE_ALL_FILES_ACCESS_PERMISSION");
                    startActivity(i2);
                    return;
                } catch (Throwable ignored2) {
                }
            }
        }
        requestPermissions(new String[]{
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
                Manifest.permission.READ_EXTERNAL_STORAGE
        }, REQ_STORAGE);
    }

    private void refreshPermissionsAsync() {
        hasReadLogs = (checkSelfPermission("android.permission.READ_LOGS") == PackageManager.PERMISSION_GRANTED);
        hasStorageAccess = checkAllFilesManager();
        executor.execute(new Runnable() {
            @Override
            public void run() {
                CmdResult r = runCmd(new String[]{"su", "-c", "id"});
                hasRoot = (r.code == 0 && r.output.contains("uid=0"));
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (hasRoot) {
                            statusBadge.setText("Root 增强模式 (uid=0) · 完整 Logcat + Dmesg + AVC");
                            statusBadge.setTextColor(Color.parseColor("#34D399"));
                            permHintView.setText("已自动启用 Root 通道，免额外授权直写 /sdcard/ 根目录。");
                            btnPermStorage.setVisibility(View.GONE);
                            btnCopyAdb.setVisibility(View.GONE);
                        } else if (hasReadLogs) {
                            statusBadge.setText("免 Root 完整模式 (READ_LOGS 已授权)");
                            statusBadge.setTextColor(Color.parseColor("#34D399"));
                            permHintView.setText(hasStorageAccess
                                    ? "根目录写入权限已开启，可直接导出全部系统日志到 /sdcard/。"
                                    : "请点下方「开启根目录权限」直写 /sdcard/（未开启时自动存到应用目录）。");
                            btnPermStorage.setVisibility(hasStorageAccess ? View.GONE : View.VISIBLE);
                            btnCopyAdb.setVisibility(View.GONE);
                        } else {
                            statusBadge.setText("免 Root 模式 · 待授予 READ_LOGS（仅需电脑执行一次 ADB）");
                            statusBadge.setTextColor(Color.parseColor("#FBBF24"));
                            permHintView.setText("未授权 READ_LOGS 时 Android 会限制仅抓取本应用日志；点右侧复制命令用 ADB/无线调试授权一次即永久生效。");
                            btnPermStorage.setVisibility(hasStorageAccess ? View.GONE : View.VISIBLE);
                            btnCopyAdb.setVisibility(View.VISIBLE);
                        }
                    }
                });
            }
        });
    }

    private File resolveWritableOutputFile(String fileName) {
        if (hasStorageAccess) {
            File rootFile = new File(EXPORT_ROOT, fileName);
            try {
                if (rootFile.createNewFile()) {
                    return rootFile;
                }
            } catch (Throwable ignored) {
            }
        }
        File extDir = getExternalFilesDir(null);
        if (extDir != null) {
            if (!extDir.exists()) {
                extDir.mkdirs();
            }
            return new File(extDir, fileName);
        }
        return new File(getFilesDir(), fileName);
    }

    private void exportSnapshot(final boolean full) {
        final String filter = sanitizeFilter(filterInput.getText().toString().trim());
        setBusy(true, full ? "正在抓取完整系统日志..." : "正在抓取报错与 AVC 日志...");
        executor.execute(new Runnable() {
            @Override
            public void run() {
                String ts = new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(new Date());
                String tag = full ? "full" : "err";
                String fileName = "MuneotLog_" + tag + "_" + ts + ".txt";

                if (hasRoot) {
                    exportWithRoot(EXPORT_ROOT + "/" + fileName, full, filter);
                } else {
                    exportRootless(fileName, full, filter);
                }
            }
        });
    }

    private void exportWithRoot(final String outFile, boolean full, String filter) {
        StringBuilder sh = new StringBuilder();
        sh.append("OUT='").append(outFile).append("'\n");
        sh.append("{\n");
        sh.append("  echo '================ MuneotOS Log Dump (Root) ================'\n");
        sh.append("  echo \"Time: $(date '+%Y-%m-%d %H:%M:%S %Z')\"\n");
        sh.append("  echo \"Build: $(getprop ro.build.display.id) | Model: $(getprop ro.product.model)\"\n");
        sh.append("  echo \"Android: $(getprop ro.build.version.release) (SDK $(getprop ro.build.version.sdk)) | SELinux: $(getenforce)\"\n");
        sh.append("  echo \"Kernel: $(uname -a)\"\n");
        sh.append("  echo '================ AVC Denials Summary ================'\n");
        sh.append("  (dmesg 2>/dev/null; logcat -b all -d 2>/dev/null) | grep -i 'avc:.*denied' | tail -n 120 || true\n");
        if (full) {
            sh.append("  echo ''\n");
            sh.append("  echo '================ DMESG (Kernel) ================'\n");
            if (filter.isEmpty()) {
                sh.append("  dmesg 2>/dev/null || true\n");
            } else {
                sh.append("  dmesg 2>/dev/null | grep -iE '").append(filter).append("' || true\n");
            }
            sh.append("  echo ''\n");
            sh.append("  echo '================ LOGCAT ALL ================'\n");
            if (filter.isEmpty()) {
                sh.append("  logcat -b all -v threadtime -d 2>/dev/null || true\n");
            } else {
                sh.append("  logcat -b all -v threadtime -d 2>/dev/null | grep -iE '").append(filter).append("' || true\n");
            }
        } else {
            sh.append("  echo ''\n");
            sh.append("  echo '================ CRASH BUFFER ================'\n");
            sh.append("  logcat -b crash -v threadtime -d 2>/dev/null || true\n");
            sh.append("  echo ''\n");
            sh.append("  echo '================ LOGCAT ERRORS (*:E) ================'\n");
            if (filter.isEmpty()) {
                sh.append("  logcat -b main,system,events -v threadtime -d '*:E' 2>/dev/null | tail -n 800 || true\n");
            } else {
                sh.append("  logcat -b all -v threadtime -d 2>/dev/null | grep -iE '").append(filter).append("' | tail -n 800 || true\n");
            }
        }
        sh.append("} > \"$OUT\"\n");
        sh.append("chmod 0644 \"$OUT\" 2>/dev/null || true\n");
        sh.append("ls -lh \"$OUT\"\n");
        sh.append("echo '---TAIL---'\n");
        sh.append("tail -n 35 \"$OUT\"\n");

        final CmdResult res = runCmd(new String[]{"su", "-c", sh.toString()});
        mainHandler.post(new Runnable() {
            @Override
            public void run() {
                setBusy(false, null);
                if (res.code == 0) {
                    lastExportFile = outFile;
                    String[] parts = res.output.split("---TAIL---", 2);
                    String sizeLine = parts[0].trim();
                    String tail = parts.length > 1 ? parts[1].trim() : "";
                    lastPathView.setText("已导出: " + outFile + "\n" + sizeLine);
                    previewView.setText(tail.isEmpty() ? "(导出成功，文件为空或无匹配过滤词)" : tail);
                    toast("导出成功: " + outFile);
                } else {
                    previewView.setText("导出失败 (exit=" + res.code + "):\n" + res.output);
                    toast("导出失败，请查看下方输出");
                }
            }
        });
    }

    private void exportRootless(String fileName, boolean full, String filter) {
        final File out = resolveWritableOutputFile(fileName);
        Pattern pat = null;
        if (!filter.isEmpty()) {
            try {
                pat = Pattern.compile(filter, Pattern.CASE_INSENSITIVE);
            } catch (Throwable ignored) {
            }
        }
        final List<String> tailLines = new ArrayList<String>();
        String errMsg = null;
        try {
            BufferedWriter bw = new BufferedWriter(new FileWriter(out, false));
            try {
                bw.write("================ MuneotOS Log Dump (Rootless) ================\n");
                bw.write("Time: " + new SimpleDateFormat("yyyy-MM-dd HH:mm:ss Z", Locale.US).format(new Date()) + "\n");
                bw.write("Build: " + Build.DISPLAY + " | Model: " + Build.MODEL + " | Android: " + Build.VERSION.RELEASE + " (SDK " + Build.VERSION.SDK_INT + ")\n");
                bw.write("READ_LOGS granted: " + hasReadLogs + "\n\n");

                if (full) {
                    bw.write("================ LOGCAT ALL ================\n");
                    streamCmdToWriter(new String[]{"logcat", "-b", "all", "-v", "threadtime", "-d"}, pat, bw, tailLines, 0);
                } else {
                    bw.write("================ CRASH BUFFER ================\n");
                    streamCmdToWriter(new String[]{"logcat", "-b", "crash", "-v", "threadtime", "-d"}, pat, bw, tailLines, 0);
                    bw.write("\n================ LOGCAT ERRORS (*:E) ================\n");
                    if (pat == null) {
                        streamCmdToWriter(new String[]{"logcat", "-b", "main,system,events", "-v", "threadtime", "-d", "*:E"}, null, bw, tailLines, 800);
                    } else {
                        streamCmdToWriter(new String[]{"logcat", "-b", "all", "-v", "threadtime", "-d"}, pat, bw, tailLines, 800);
                    }
                }
            } finally {
                bw.close();
            }
        } catch (Throwable e) {
            errMsg = e.toString();
        }

        final String finalErr = errMsg;
        final String path = out.getAbsolutePath();
        final long kb = Math.max(1L, out.length() / 1024L);
        final StringBuilder tailSb = new StringBuilder();
        for (String l : tailLines) {
            tailSb.append(l).append('\n');
        }
        mainHandler.post(new Runnable() {
            @Override
            public void run() {
                setBusy(false, null);
                if (finalErr == null) {
                    lastExportFile = path;
                    lastPathView.setText("已导出: " + path + " (" + kb + " KB)");
                    String t = tailSb.toString().trim();
                    previewView.setText(t.isEmpty() ? "(导出成功，但内容为空；如未授权 READ_LOGS 请先执行一次 ADB 授权)" : t);
                    toast("导出成功: " + path);
                } else {
                    previewView.setText("导出失败: " + finalErr);
                    toast("导出失败，请先开启根目录存储权限");
                }
            }
        });
    }

    private void streamCmdToWriter(String[] cmd, Pattern filterPat, BufferedWriter bw, List<String> tailLines, int maxLines) throws Exception {
        Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
        List<String> buf = maxLines > 0 ? new ArrayList<String>() : null;
        BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
        try {
            String line;
            while ((line = br.readLine()) != null) {
                if (filterPat != null && !filterPat.matcher(line).find()) {
                    continue;
                }
                if (buf != null) {
                    buf.add(line);
                    if (buf.size() > maxLines) {
                        buf.remove(0);
                    }
                } else {
                    bw.write(line);
                    bw.write('\n');
                    tailLines.add(line);
                    if (tailLines.size() > 35) {
                        tailLines.remove(0);
                    }
                }
            }
        } finally {
            br.close();
        }
        if (buf != null) {
            for (String s : buf) {
                bw.write(s);
                bw.write('\n');
                tailLines.add(s);
                if (tailLines.size() > 35) {
                    tailLines.remove(0);
                }
            }
        }
        p.waitFor();
    }

    private void toggleRecording() {
        if (!isRecording) {
            final String filter = sanitizeFilter(filterInput.getText().toString().trim());
            final String ts = new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(new Date());
            final String fileName = "MuneotLog_rec_" + ts + ".txt";

            if (hasRoot) {
                executor.execute(new Runnable() {
                    @Override
                    public void run() {
                        final String outFile = EXPORT_ROOT + "/" + fileName;
                        String pidFile = "/data/local/tmp/muneot_logrec.pid";
                        String cmd = filter.isEmpty()
                                ? "nohup logcat -b all -v threadtime > '" + outFile + "' 2>&1 & echo $! > " + pidFile
                                : "nohup sh -c \"logcat -b all -v threadtime | grep -iE '" + filter + "'\" > '" + outFile + "' 2>&1 & echo $! > " + pidFile;
                        final CmdResult r = runCmd(new String[]{"su", "-c", cmd});
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                if (r.code == 0) {
                                    onRecordStarted(outFile);
                                } else {
                                    toast("启动录制失败: " + r.output);
                                }
                            }
                        });
                    }
                });
            } else {
                final File out = resolveWritableOutputFile(fileName);
                final String outPath = out.getAbsolutePath();
                onRecordStarted(outPath);
                Thread t = new Thread(new Runnable() {
                    @Override
                    public void run() {
                        Pattern pat = null;
                        if (!filter.isEmpty()) {
                            try {
                                pat = Pattern.compile(filter, Pattern.CASE_INSENSITIVE);
                            } catch (Throwable ignored) {
                            }
                        }
                        try {
                            Process p = new ProcessBuilder("logcat", "-b", "all", "-v", "threadtime")
                                    .redirectErrorStream(true).start();
                            localRecProcess = p;
                            BufferedWriter bw = new BufferedWriter(new FileWriter(out, false));
                            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
                            try {
                                String line;
                                while (isRecording && (line = br.readLine()) != null) {
                                    if (pat != null && !pat.matcher(line).find()) {
                                        continue;
                                    }
                                    bw.write(line);
                                    bw.write('\n');
                                    bw.flush();
                                }
                            } finally {
                                br.close();
                                bw.close();
                            }
                        } catch (Throwable ignored) {
                        }
                    }
                });
                t.start();
            }
        } else {
            final String out = currentRecordFile;
            isRecording = false;
            if (hasRoot) {
                executor.execute(new Runnable() {
                    @Override
                    public void run() {
                        String pidFile = "/data/local/tmp/muneot_logrec.pid";
                        String stopCmd = "if [ -f " + pidFile + " ]; then PID=$(cat " + pidFile + "); kill -TERM $PID 2>/dev/null || true; pkill -P $PID 2>/dev/null || true; rm -f " + pidFile + "; fi; "
                                + "pkill -f 'logcat -b all -v threadtime' 2>/dev/null || true; "
                                + "chmod 0644 '" + out + "' 2>/dev/null || true; "
                                + "ls -lh '" + out + "' 2>/dev/null || true; echo '---TAIL---'; tail -n 30 '" + out + "' 2>/dev/null || true";
                        final CmdResult r = runCmd(new String[]{"su", "-c", stopCmd});
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                btnRecord.setText("开始实时录制");
                                setButtonColor(btnRecord, "#B45309");
                                String[] parts = r.output.split("---TAIL---", 2);
                                lastPathView.setText("录制已保存: " + out + "\n" + parts[0].trim());
                                previewView.setText(parts.length > 1 ? parts[1].trim() : "录制已停止");
                                toast("录制已保存");
                            }
                        });
                    }
                });
            } else {
                Process p = localRecProcess;
                localRecProcess = null;
                if (p != null) {
                    p.destroy();
                }
                btnRecord.setText("开始实时录制");
                setButtonColor(btnRecord, "#B45309");
                File f = new File(out);
                long kb = Math.max(1L, f.length() / 1024L);
                lastPathView.setText("录制已保存: " + out + " (" + kb + " KB)");
                previewView.setText("免 Root 实时录制已停止并保存到:\n" + out);
                toast("录制已保存");
            }
        }
    }

    private void onRecordStarted(String outPath) {
        isRecording = true;
        currentRecordFile = outPath;
        lastExportFile = outPath;
        btnRecord.setText("停止录制并保存");
        setButtonColor(btnRecord, "#DC2626");
        lastPathView.setText("正在实时录制 -> " + outPath);
        previewView.setText("实时录制已启动，请去复现 Bug，完成后回这里点「停止录制并保存」。");
        toast("开始录制日志");
    }

    private void clearBuffers() {
        executor.execute(new Runnable() {
            @Override
            public void run() {
                final CmdResult r = hasRoot
                        ? runCmd(new String[]{"su", "-c", "logcat -b all -c"})
                        : runCmd(new String[]{"logcat", "-b", "all", "-c"});
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (r.code == 0) {
                            toast("已清空系统日志缓冲，可开始复现问题");
                            previewView.setText("logcat -b all -c 执行成功。");
                        } else {
                            toast("清空失败: " + r.output);
                        }
                    }
                });
            }
        });
    }

    private void copyText(String label, String text, String toastMsg) {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm != null) {
            cm.setPrimaryClip(ClipData.newPlainText(label, text));
            toast(toastMsg);
        }
    }

    private void setBusy(boolean busy, String msg) {
        btnFull.setEnabled(!busy);
        btnErr.setEnabled(!busy);
        btnClear.setEnabled(!busy);
        if (busy && msg != null) {
            previewView.setText(msg);
        }
    }

    private String sanitizeFilter(String raw) {
        return raw.replace("'", "").replace("\"", "").replace(";", "").replace("`", "").replace("$", "");
    }

    private CmdResult runCmd(String[] cmd) {
        StringBuilder sb = new StringBuilder();
        int code = -1;
        try {
            Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
            try {
                String line;
                while ((line = br.readLine()) != null) {
                    sb.append(line).append('\n');
                }
            } finally {
                br.close();
            }
            code = p.waitFor();
        } catch (Exception e) {
            sb.append(e.toString());
        }
        return new CmdResult(code, sb.toString());
    }

    private static class CmdResult {
        final int code;
        final String output;
        CmdResult(int code, String output) {
            this.code = code;
            this.output = output;
        }
    }

    private LinearLayout makeCard() {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        int p = dp(14);
        card.setPadding(p, p, p, p);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.parseColor("#1A1F2B"));
        bg.setCornerRadius(dp(14));
        bg.setStroke(dp(1), Color.parseColor("#262D3D"));
        card.setBackground(bg);
        return card;
    }

    private Button makeButton(String text, String hexColor, int textColor) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(textColor);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        b.setTypeface(Typeface.DEFAULT_BOLD);
        b.setGravity(Gravity.CENTER);
        setButtonColor(b, hexColor);
        return b;
    }

    private void setButtonColor(Button b, String hexColor) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.parseColor(hexColor));
        bg.setCornerRadius(dp(12));
        b.setBackground(bg);
    }

    private LinearLayout.LayoutParams cardParams() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(10);
        return lp;
    }

    private LinearLayout.LayoutParams btnParams() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(48));
        lp.topMargin = dp(10);
        return lp;
    }

    private int dp(int v) {
        return (int) TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics());
    }

    private void toast(String msg) {
        Toast.makeText(this, msg, Toast.LENGTH_SHORT).show();
    }
}
