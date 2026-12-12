package com.warsaw.k90umonitor;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MonitorActivity extends Activity {
    private final ExecutorService exec = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private boolean visible = false;
    private int currentTab = 0; // 0=Overview, 1=AppRank, 2=Timeline
    private int sortMode = 0;   // 0=totalMah, 1=avgPowerW, 2=bgSec

    private TextView txtHeader;
    private Button btnPermUsage, btnPermBatt;
    private Button btnTab0, btnTab1, btnTab2;
    private LinearLayout panelOverview, panelRank, panelTimeline;

    // Overview widgets
    private TextView txtBgSummary, txtPower, txtBattery, txtMem, txtCpu, txtFan;
    private Button btnBgService, btnFloat;

    // Rank widgets
    private Button btnSort0, btnSort1, btnSort2;
    private TextView txtRankSummary;
    private LinearLayout rankListContainer;

    // Timeline widgets
    private TextView txtCsvPath, txtTimeline;

    private final Runnable poll = new Runnable() {
        @Override
        public void run() {
            if (!visible) return;
            exec.execute(new Runnable() {
                @Override
                public void run() {
                    final MetricsReader.Snapshot s = (PowerMonitorService.running && PowerMonitorService.latestSnapshot != null)
                            ? PowerMonitorService.latestSnapshot
                            : MetricsReader.read(MonitorActivity.this);
                    final PowerStatsStore store = PowerStatsStore.get(MonitorActivity.this);
                    final PowerStatsStore.Summary sum = store.getSummaryCopy();
                    final List<PowerStatsStore.AppStat> ranked = (currentTab == 1)
                            ? store.getSortedStats(sortMode) : null;
                    final List<String> timeline = (currentTab == 2)
                            ? store.getRecentTimeline() : null;
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            if (!visible) return;
                            render(s, sum, ranked, timeline);
                        }
                    });
                }
            });
            mainHandler.postDelayed(this, 1000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        LinearLayout outer = new LinearLayout(this);
        outer.setOrientation(LinearLayout.VERTICAL);
        outer.setBackgroundColor(Color.parseColor("#111318"));

        // Header + Permission banner + Tab bar (sticky top)
        LinearLayout topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.VERTICAL);
        topBar.setPadding(dp(16), dp(18), dp(16), dp(8));
        outer.addView(topBar);

        txtHeader = new TextView(this);
        txtHeader.setText("K90U 功耗持久监测");
        txtHeader.setTextColor(Color.parseColor("#38BDF8"));
        txtHeader.setTextSize(TypedValue.COMPLEX_UNIT_SP, 19);
        topBar.addView(txtHeader);

        // Permission quick action buttons (auto-hide once granted)
        btnPermUsage = makeActionBtn("点击授权【使用情况访问】→ 解锁各软件前/后台功耗统计", "#B45309");
        btnPermUsage.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                try {
                    startActivity(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS));
                } catch (Throwable ignored) {}
            }
        });
        topBar.addView(btnPermUsage, marginTopLp(8, dp(38)));

        btnPermBatt = makeActionBtn("点击开启【忽略电池优化】→ 锁屏待机永不掉后台", "#7C2D12");
        btnPermBatt.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                try {
                    Intent i = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                            Uri.parse("package:" + getPackageName()));
                    startActivity(i);
                } catch (Throwable t) {
                    try {
                        startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
                    } catch (Throwable ignored) {}
                }
            }
        });
        topBar.addView(btnPermBatt, marginTopLp(6, dp(38)));

        // 3 Tabs
        LinearLayout tabRow = new LinearLayout(this);
        tabRow.setOrientation(LinearLayout.HORIZONTAL);
        topBar.addView(tabRow, marginTopLp(10, dp(38)));

        btnTab0 = makeTabBtn("实时总览", 0);
        btnTab1 = makeTabBtn("软件功耗榜", 1);
        btnTab2 = makeTabBtn("历史时间轴", 2);
        tabRow.addView(btnTab0, weightLp(0));
        tabRow.addView(btnTab1, weightLp(6));
        tabRow.addView(btnTab2, weightLp(6));

        // Scrollable body
        ScrollView scroll = new ScrollView(this);
        LinearLayout body = new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(dp(16), dp(4), dp(16), dp(24));
        scroll.addView(body);
        outer.addView(scroll, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        buildOverviewPanel(body);
        buildRankPanel(body);
        buildTimelinePanel(body);

        switchTab(0);
        setContentView(outer);
    }

    private void buildOverviewPanel(LinearLayout parent) {
        panelOverview = new LinearLayout(this);
        panelOverview.setOrientation(LinearLayout.VERTICAL);
        parent.addView(panelOverview);

        // Persistent Background Monitor toggle + summary
        btnBgService = makeActionBtn("开启后台持久监测（锁屏/待机不掉）", "#059669");
        btnBgService.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (PowerMonitorService.running) {
                    PowerMonitorService.stopSelfService(MonitorActivity.this);
                } else {
                    PowerMonitorService.startSelf(MonitorActivity.this);
                }
                mainHandler.postDelayed(new Runnable() {
                    @Override
                    public void run() { updateServiceBtns(); }
                }, 200);
            }
        });
        panelOverview.addView(btnBgService, marginTopLp(6, dp(46)));

        txtBgSummary = addCard(panelOverview, "持久统计（亮屏 vs 息屏待机）", "#34D399", 13);
        txtPower = addCard(panelOverview, "实时功耗与电流", "#4ADE80", 18);
        txtBattery = addCard(panelOverview, "电池与温度", "#FBBF24", 14);
        txtMem = addCard(panelOverview, "内存占用", "#60A5FA", 14);
        txtCpu = addCard(panelOverview, "8 核 CPU 实时频率 (MHz)", "#A78BFA", 13);
        txtFan = addCard(panelOverview, "主动散热风扇", "#38BDF8", 13);

        // Quick fan speed bar
        LinearLayout fanRow = new LinearLayout(this);
        fanRow.setOrientation(LinearLayout.HORIZONTAL);
        panelOverview.addView(fanRow, marginTopLp(8, dp(38)));
        String[] modes = { "auto", "0", "1", "2", "3", "4" };
        String[] names = { "自动", "关", "1档", "2档", "3档", "4档" };
        for (int i = 0; i < modes.length; i++) {
            final String m = modes[i];
            Button b = new Button(this);
            b.setText(names[i]);
            b.setAllCaps(false);
            b.setTextColor(Color.WHITE);
            b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
            b.setBackground(makeBg("#262C38", 10));
            b.setPadding(0, 0, 0, 0);
            b.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    exec.execute(new Runnable() {
                        @Override
                        public void run() { MetricsReader.queryFan("SET " + m + "\n"); }
                    });
                }
            });
            fanRow.addView(b, weightLp(i == 0 ? 0 : 5));
        }

        btnFloat = makeActionBtn("开启桌面悬浮窗（可拖动，游戏内可见）", "#0284C7");
        btnFloat.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) { toggleFloat(); }
        });
        panelOverview.addView(btnFloat, marginTopLp(12, dp(46)));
    }

    private void buildRankPanel(LinearLayout parent) {
        panelRank = new LinearLayout(this);
        panelRank.setOrientation(LinearLayout.VERTICAL);
        parent.addView(panelRank);

        LinearLayout sortRow = new LinearLayout(this);
        sortRow.setOrientation(LinearLayout.HORIZONTAL);
        panelRank.addView(sortRow, marginTopLp(6, dp(34)));

        btnSort0 = makeSortBtn("按总耗电", 0);
        btnSort1 = makeSortBtn("按平均功率", 1);
        btnSort2 = makeSortBtn("按后台活跃", 2);
        sortRow.addView(btnSort0, weightLp(0));
        sortRow.addView(btnSort1, weightLp(6));
        sortRow.addView(btnSort2, weightLp(6));

        txtRankSummary = addCard(panelRank, "前/后台总览（息屏待机单独核算）", "#38BDF8", 13);

        rankListContainer = new LinearLayout(this);
        rankListContainer.setOrientation(LinearLayout.VERTICAL);
        panelRank.addView(rankListContainer, marginTopLp(6, LinearLayout.LayoutParams.WRAP_CONTENT));
    }

    private void buildTimelinePanel(LinearLayout parent) {
        panelTimeline = new LinearLayout(this);
        panelTimeline.setOrientation(LinearLayout.VERTICAL);
        parent.addView(panelTimeline);

        txtCsvPath = addCard(panelTimeline, "持久化落盘路径（重启/锁屏不丢，可导出到电脑）", "#93C5FD", 12);
        txtCsvPath.setText(PowerStatsStore.get(this).getTimelineFile().getAbsolutePath());

        Button btnClear = makeActionBtn("清空累计统计与历史日志（重新测一轮）", "#991B1B");
        btnClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                exec.execute(new Runnable() {
                    @Override
                    public void run() { PowerStatsStore.get(MonitorActivity.this).clearAll(); }
                });
            }
        });
        panelTimeline.addView(btnClear, marginTopLp(10, dp(42)));

        txtTimeline = addCard(panelTimeline, "最近 40 条实时采样（每 2 秒一条，含亮/息屏）", "#D1D5DB", 11);
    }

    private void switchTab(int idx) {
        currentTab = idx;
        panelOverview.setVisibility(idx == 0 ? View.VISIBLE : View.GONE);
        panelRank.setVisibility(idx == 1 ? View.VISIBLE : View.GONE);
        panelTimeline.setVisibility(idx == 2 ? View.VISIBLE : View.GONE);
        btnTab0.setBackground(makeBg(idx == 0 ? "#0284C7" : "#1F2430", 10));
        btnTab1.setBackground(makeBg(idx == 1 ? "#0284C7" : "#1F2430", 10));
        btnTab2.setBackground(makeBg(idx == 2 ? "#0284C7" : "#1F2430", 10));
        updateSortBtns();
    }

    private void updateSortBtns() {
        btnSort0.setBackground(makeBg(sortMode == 0 ? "#059669" : "#1F2430", 8));
        btnSort1.setBackground(makeBg(sortMode == 1 ? "#059669" : "#1F2430", 8));
        btnSort2.setBackground(makeBg(sortMode == 2 ? "#059669" : "#1F2430", 8));
    }

    private void updatePermissionsBanner() {
        boolean hasUsage = PowerMonitorService.hasUsagePermission(this);
        btnPermUsage.setVisibility(hasUsage ? View.GONE : View.VISIBLE);

        boolean ignoringBatt = false;
        try {
            PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm != null) ignoringBatt = pm.isIgnoringBatteryOptimizations(getPackageName());
        } catch (Throwable ignored) {}
        btnPermBatt.setVisibility(ignoringBatt ? View.GONE : View.VISIBLE);
    }

    private void updateServiceBtns() {
        if (PowerMonitorService.running) {
            btnBgService.setText("后台持久监测运行中（锁屏/待机不掉 · 点击停止）");
            btnBgService.setBackground(makeBg("#047857", 12));
        } else {
            btnBgService.setText("开启后台持久监测（锁屏/待机不掉，自动落盘）");
            btnBgService.setBackground(makeBg("#059669", 12));
        }
        if (FloatingMonitorService.running) {
            btnFloat.setText("关闭桌面悬浮窗监测");
            btnFloat.setBackground(makeBg("#DC2626", 12));
        } else {
            btnFloat.setText("开启桌面悬浮窗（可拖动，游戏内可见）");
            btnFloat.setBackground(makeBg("#0284C7", 12));
        }
    }

    private void toggleFloat() {
        if (FloatingMonitorService.running) {
            stopService(new Intent(this, FloatingMonitorService.class));
            mainHandler.postDelayed(new Runnable() {
                @Override
                public void run() { updateServiceBtns(); }
            }, 150);
            return;
        }
        if (!Settings.canDrawOverlays(this)) {
            Intent i = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:" + getPackageName()));
            startActivity(i);
            return;
        }
        startService(new Intent(this, FloatingMonitorService.class));
        mainHandler.postDelayed(new Runnable() {
            @Override
            public void run() { updateServiceBtns(); }
        }, 150);
    }

    private void render(MetricsReader.Snapshot s, PowerStatsStore.Summary sum,
                        List<PowerStatsStore.AppStat> ranked, List<String> timeline) {
        updatePermissionsBanner();
        updateServiceBtns();

        if (s != null) {
            txtHeader.setText(s.model + " (" + s.device + ") · "
                    + (PowerMonitorService.running ? "持久监测中" : "未开启后台"));
        }

        if (currentTab == 0 && s != null) {
            String sumTxt = "亮屏: " + PowerStatsStore.fmtDuration(sum.screenOnSec)
                    + " · 均功 " + String.format(Locale.US, "%.2fW", sum.screenOnAvgW())
                    + " · 耗电 " + String.format(Locale.US, "%.1fmAh", sum.screenOnMah)
                    + "\n息屏待机: " + PowerStatsStore.fmtDuration(sum.screenOffSec)
                    + " · 均功 " + String.format(Locale.US, "%.2fW", sum.screenOffAvgW())
                    + " (" + Math.round(sum.screenOffAvgMa()) + "mA)"
                    + " · 耗电 " + String.format(Locale.US, "%.1fmAh", sum.screenOffMah);
            txtBgSummary.setText(sumTxt);
            txtPower.setText(MetricsReader.fmt1(s.powerW) + " W   |   "
                    + Math.round(s.currentMa) + " mA (" + s.chargeState + ")");
            txtBattery.setText("电量: " + s.level + "%   电压: "
                    + String.format(Locale.US, "%.2fV", s.voltageV)
                    + "   电池温度: " + MetricsReader.fmt1(s.tempC) + " °C");
            txtMem.setText("已用 " + s.memUsedMb + " MB / 共 " + s.memTotalMb + " MB");
            txtCpu.setText(s.cpuFreqs);
            txtFan.setText(s.fanStatus);
        } else if (currentTab == 1 && ranked != null) {
            txtRankSummary.setText("累计采集: "
                    + PowerStatsStore.fmtDuration(sum.screenOnSec + sum.screenOffSec)
                    + " | 亮屏耗电 " + String.format(Locale.US, "%.1f mAh", sum.screenOnMah)
                    + " | 息屏待机 " + String.format(Locale.US, "%.2fW (%.1f mAh)",
                            sum.screenOffAvgW(), sum.screenOffMah));
            rankListContainer.removeAllViews();
            if (ranked.isEmpty()) {
                TextView empty = new TextView(this);
                empty.setText("暂无记录：请先在【实时总览】开启后台持久监测并授予【使用情况访问】权限。");
                empty.setTextColor(Color.parseColor("#9CA3AF"));
                empty.setPadding(dp(8), dp(14), dp(8), dp(14));
                rankListContainer.addView(empty);
            } else {
                int limit = Math.min(ranked.size(), 30);
                for (int i = 0; i < limit; i++) {
                    PowerStatsStore.AppStat st = ranked.get(i);
                    rankListContainer.addView(buildAppRankCard(i + 1, st));
                }
            }
        } else if (currentTab == 2 && timeline != null) {
            if (timeline.isEmpty()) {
                txtTimeline.setText("暂无采样记录，请先开启后台持久监测。");
            } else {
                StringBuilder sb = new StringBuilder();
                for (String line : timeline) {
                    sb.append(line).append("\n");
                }
                txtTimeline.setText(sb.toString().trim());
            }
        }
    }

    private View buildAppRankCard(int rank, PowerStatsStore.AppStat st) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(12), dp(10), dp(12), dp(10));
        boolean isScreenOff = PowerStatsStore.PKG_SCREEN_OFF.equals(st.pkg);
        card.setBackground(makeBg(isScreenOff ? "#1E293B" : "#1B1F27", 12));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(8);
        card.setLayoutParams(lp);

        TextView t1 = new TextView(this);
        t1.setText("#" + rank + "  " + st.label + "   ·   总耗电 "
                + String.format(Locale.US, "%.2f mAh", st.totalMah()));
        t1.setTextColor(Color.parseColor(isScreenOff ? "#38BDF8" : "#F3F4F6"));
        t1.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        card.addView(t1);

        TextView t2 = new TextView(this);
        String fgLine = "前台: " + PowerStatsStore.fmtDuration(st.fgSec)
                + " · 均功 " + String.format(Locale.US, "%.2fW", st.avgFgPowerW())
                + " · 峰值 " + MetricsReader.fmt1(st.peakPowerW) + "W"
                + " · 耗电 " + String.format(Locale.US, "%.2fmAh", st.fgMah)
                + " · 最高 " + MetricsReader.fmt1(st.maxTempC) + "°C";
        String bgLine = (st.bgSec > 0 || st.bgWakeCount > 0)
                ? ("\n后台活跃: " + PowerStatsStore.fmtDuration(st.bgSec)
                    + " · 唤醒 " + st.bgWakeCount + "次"
                    + " · 估算 " + String.format(Locale.US, "%.2fmAh", st.bgEstMah))
                : "";
        t2.setText(fgLine + bgLine + "\n" + st.pkg);
        t2.setTextColor(Color.parseColor(st.bgSec > 30 ? "#FCA5A5" : "#9CA3AF"));
        t2.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        LinearLayout.LayoutParams t2lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        t2lp.topMargin = dp(3);
        card.addView(t2, t2lp);
        return card;
    }

    private TextView addCard(LinearLayout parent, String title, String colorHex, int textSp) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(12), dp(10), dp(12), dp(10));
        card.setBackground(makeBg("#1B1F27", 12));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(8);
        parent.addView(card, lp);

        TextView t = new TextView(this);
        t.setText(title);
        t.setTextColor(Color.parseColor("#9CA3AF"));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        card.addView(t);

        TextView v = new TextView(this);
        v.setText("读取中...");
        v.setTextColor(Color.parseColor(colorHex));
        v.setTextSize(TypedValue.COMPLEX_UNIT_SP, textSp);
        LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        vlp.topMargin = dp(3);
        card.addView(v, vlp);
        return v;
    }

    private Button makeActionBtn(String text, String colorHex) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        b.setGravity(Gravity.CENTER);
        b.setBackground(makeBg(colorHex, 12));
        b.setPadding(dp(8), 0, dp(8), 0);
        return b;
    }

    private Button makeTabBtn(String text, final int idx) {
        Button b = makeActionBtn(text, "#1F2430");
        b.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) { switchTab(idx); }
        });
        return b;
    }

    private Button makeSortBtn(String text, final int mode) {
        Button b = makeActionBtn(text, "#1F2430");
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        b.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                sortMode = mode;
                updateSortBtns();
            }
        });
        return b;
    }

    private LinearLayout.LayoutParams marginTopLp(int topDp, int heightPx) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, heightPx);
        lp.topMargin = dp(topDp);
        return lp;
    }

    private LinearLayout.LayoutParams weightLp(int leftDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.MATCH_PARENT, 1f);
        if (leftDp > 0) lp.leftMargin = dp(leftDp);
        return lp;
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
        mainHandler.removeCallbacks(poll);
        mainHandler.post(poll);
    }

    @Override
    protected void onPause() {
        super.onPause();
        visible = false;
        mainHandler.removeCallbacks(poll);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        exec.shutdownNow();
    }

    private GradientDrawable makeBg(String hex, int radiusDp) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(Color.parseColor(hex));
        d.setCornerRadius(dp(radiusDp));
        return d;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
