package com.warsaw.dsufancontrol;

import android.app.Activity;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class FanControlActivity extends Activity {
    private static final String[] MODES = { "auto", "0", "1", "2", "3", "4" };
    private static final String[] LABELS = {
        "自动温控 (≥38°C 起转)",
        "关闭 (0 RPM)",
        "1 档 · 12000 RPM",
        "2 档 · 14000 RPM",
        "3 档 · 16000 RPM",
        "4 档 · 19800 RPM (满速)"
    };

    private final ExecutorService exec = Executors.newSingleThreadExecutor();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private TextView statusTitle;
    private TextView statusDetail;
    private final Button[] buttons = new Button[MODES.length];
    private boolean visible = false;

    private final Runnable pollTask = new Runnable() {
        @Override
        public void run() {
            if (!visible) return;
            refreshAsync();
            mainHandler.postDelayed(this, 1500);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.parseColor("#121316"));

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(20);
        root.setPadding(pad, dp(28), pad, pad);
        scroll.addView(root);

        TextView header = new TextView(this);
        header.setText("Redmi K90 Ultra 主动散热风扇");
        header.setTextColor(Color.WHITE);
        header.setTextSize(TypedValue.COMPLEX_UNIT_SP, 21);
        root.addView(header);

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(18), dp(16), dp(18), dp(16));
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setColor(Color.parseColor("#1E2229"));
        cardBg.setCornerRadius(dp(16));
        card.setBackground(cardBg);
        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        cardLp.topMargin = dp(16);
        cardLp.bottomMargin = dp(18);
        root.addView(card, cardLp);

        statusTitle = new TextView(this);
        statusTitle.setText("读取中...");
        statusTitle.setTextColor(Color.parseColor("#4FC3F7"));
        statusTitle.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
        card.addView(statusTitle);

        statusDetail = new TextView(this);
        statusDetail.setText("转速: -- RPM   温度: --");
        statusDetail.setTextColor(Color.parseColor("#CBD5E1"));
        statusDetail.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        LinearLayout.LayoutParams detLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        detLp.topMargin = dp(6);
        card.addView(statusDetail, detLp);

        for (int i = 0; i < MODES.length; i++) {
            final String mode = MODES[i];
            Button btn = new Button(this);
            btn.setText(LABELS[i]);
            btn.setAllCaps(false);
            btn.setGravity(Gravity.CENTER);
            btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
            btn.setTextColor(Color.WHITE);
            btn.setBackground(makeBtnBg(false));
            btn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    setModeAsync(mode);
                }
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, dp(52));
            lp.bottomMargin = dp(10);
            root.addView(btn, lp);
            buttons[i] = btn;
        }

        TextView note = new TextView(this);
        note.setText("提示：也可在下拉控制中心添加「散热风扇」快捷开关，一键循环切档。温度 ≥54°C 自动触发最高档保护。");
        note.setTextColor(Color.parseColor("#94A3B8"));
        note.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        LinearLayout.LayoutParams noteLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        noteLp.topMargin = dp(8);
        root.addView(note, noteLp);

        setContentView(scroll);
    }

    @Override
    protected void onResume() {
        super.onResume();
        visible = true;
        mainHandler.removeCallbacks(pollTask);
        mainHandler.post(pollTask);
    }

    @Override
    protected void onPause() {
        super.onPause();
        visible = false;
        mainHandler.removeCallbacks(pollTask);
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        exec.shutdownNow();
    }

    private void refreshAsync() {
        exec.execute(new Runnable() {
            @Override
            public void run() {
                final FanClient.Status st = FanClient.getStatus();
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() { render(st); }
                });
            }
        });
    }

    private void setModeAsync(final String mode) {
        exec.execute(new Runnable() {
            @Override
            public void run() {
                final FanClient.Status st = FanClient.setMode(mode);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() { render(st); }
                });
            }
        });
    }

    private void render(FanClient.Status st) {
        if (st.error != null) {
            statusTitle.setText("未连接到 dsu_fand");
            statusDetail.setText(st.error);
            return;
        }
        statusTitle.setText("当前模式：" + st.modeLabel());
        statusDetail.setText("实测转速: " + st.rpm + " RPM    温度: " + st.temp);
        for (int i = 0; i < MODES.length; i++) {
            boolean active = MODES[i].equals(st.mode);
            buttons[i].setBackground(makeBtnBg(active));
        }
    }

    private GradientDrawable makeBtnBg(boolean active) {
        GradientDrawable d = new GradientDrawable();
        d.setCornerRadius(dp(12));
        d.setColor(Color.parseColor(active ? "#0284C7" : "#252A34"));
        return d;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }
}
