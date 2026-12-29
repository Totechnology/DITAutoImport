package io.github.ditautoimport.remote;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

public class MainActivity extends Activity {
    private static final int BG = Color.rgb(16, 18, 22);
    private static final int PANEL = Color.rgb(27, 30, 38);
    private static final int BTN = Color.rgb(44, 49, 60);
    private static final int TEXT = Color.rgb(242, 244, 248);
    private static final int SUB = Color.rgb(154, 163, 178);
    private static final int RED = Color.rgb(200, 55, 45);
    private static final int DIM_RED = Color.rgb(115, 42, 38);
    private static final int GREEN = Color.rgb(30, 122, 85);
    private static final int BLUE = Color.rgb(21, 101, 168);
    private static final int AMBER = Color.rgb(176, 112, 24);

    private final Handler ui = new Handler(Looper.getMainLooper());
    private DitApi api;
    private SharedPreferences prefs;
    private Vibrator vibrator;

    private EditText ipInput, pinInput;
    private Button connectBtn, findBtn;
    private TextView statusText, bannerText, noticeText;
    private Button afvBtn, bodyBtn, recordBtn, musicMuteBtn;
    private Button[] cutAvBtns = new Button[3];
    private Button[] cutVideoBtns = new Button[3];
    private Button[] pipBtns = new Button[6];
    private String[] pipKeys = {"Z", "X", "C", "B", "N", "M"};
    private int[][] pipPairs = {{0, 1}, {1, 0}, {0, 2}, {1, 2}, {2, 0}, {2, 1}};
    private Button[] muteBtns = new Button[4];
    private Button[] soloBtns = new Button[4];
    private Button[] camToggleBtns = new Button[4];
    private Button winLandscapeBtn, winPortraitBtn;
    private SeekBar[] levelSeeks = new SeekBar[4];
    private TextView[] levelLabels = new TextView[4];
    private LevelMeterView[] meters = new LevelMeterView[4];
    private SeekBar masterSeek;
    private TextView masterLabel;
    private LevelMeterView masterMeter;

    private final Double[] pendingLevels = new Double[4];
    private Double pendingMaster = null;
    private final boolean[] tracking = new boolean[4];
    private boolean masterTracking = false;

    private JSONObject lastState = null;
    private boolean connected = false;
    private boolean connecting = false;
    private int failCount = 0;
    private boolean pollScheduled = false;
    private boolean scanning = false;
    private String candidateFound = null;

    private final Runnable levelFlushRunnable = new Runnable() {
        @Override
        public void run() {
            if (connected) {
                for (int i = 0; i < 4; i++) {
                    if (pendingLevels[i] != null) {
                        double db = pendingLevels[i];
                        pendingLevels[i] = null;
                        sendCmd(obj("cmd", "level", "track", i, "db", db), false);
                    }
                }
                if (pendingMaster != null) {
                    double db = pendingMaster;
                    pendingMaster = null;
                    sendCmd(obj("cmd", "master", "db", db), false);
                }
            }
            ui.postDelayed(this, 90);
        }
    };

    private volatile boolean pollInFlight = false;

    private final Runnable pollRunnable = new Runnable() {
        @Override
        public void run() {
            if (!api.baseUrl.isEmpty() && !connecting && !pollInFlight) {
                pollInFlight = true;
                api.fetchStatus(new DitApi.StatusCallback() {
                    @Override
                    public void onStatus(JSONObject json) {
                        pollInFlight = false;
                        failCount = 0;
                        boolean wasDisconnected = !connected;
                        connected = true;
                        renderConnectionStatus();
                        if (wasDisconnected) setStatus("已重新连接", GREEN);
                        renderState(json);
                    }

                    @Override
                    public void onError(String message, boolean authError) {
                        pollInFlight = false;
                        if (authError) {
                            connected = false;
                            renderConnectionStatus();
                            setStatus("认证失败：" + message + "（已暂停自动重连）", RED);
                            api.baseUrl = "";
                        } else {
                            failCount++;
                            if (failCount >= 3 && connected) {
                                connected = false;
                                renderConnectionStatus();
                                setStatus("连接中断，正在自动重连…", AMBER);
                            }
                        }
                    }
                });
            }
            schedulePoll(failCount >= 3 ? 1200 : 350);
        }
    };

    private void schedulePoll(long delayMs) {
        ui.removeCallbacks(pollRunnable);
        ui.postDelayed(pollRunnable, delayMs);
    }

    private static JSONObject obj(Object... kv) {
        JSONObject o = new JSONObject();
        try {
            for (int i = 0; i < kv.length; i += 2) {
                o.put(String.valueOf(kv[i]), kv[i + 1]);
            }
        } catch (Exception ignored) { }
        return o;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private GradientDrawable roundBg(int color, int strokeColor, int radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(dp(radiusDp));
        if (strokeColor != 0) g.setStroke(dp(2), strokeColor);
        return g;
    }

    private void styleBtn(Button b, int bgColor, int textColor, String text) {
        b.setBackground(roundBg(bgColor, 0, 12));
        b.setTextColor(textColor);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextSize(15);
        b.setTypeface(null, android.graphics.Typeface.BOLD);
        b.setGravity(android.view.Gravity.CENTER);
    }

    private Button makeBtn(String label, LinearLayout row, float weight) {
        Button b = new Button(this);
        styleBtn(b, BTN, TEXT, label);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                weight > 0 ? 0 : LinearLayout.LayoutParams.WRAP_CONTENT,
                dp(54), weight);
        lp.setMargins(dp(4), dp(4), dp(4), dp(4));
        b.setLayoutParams(lp);
        b.setMinHeight(dp(50));
        row.addView(b);
        return b;
    }

    private LinearLayout panel(LinearLayout parent, String title) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(roundBg(PANEL, 0, 14));
        card.setPadding(dp(10), dp(10), dp(10), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.setMargins(dp(8), dp(8), dp(8), dp(2));
        card.setLayoutParams(lp);
        if (title != null) {
            TextView t = new TextView(this);
            t.setText(title);
            t.setTextColor(SUB);
            t.setTextSize(13);
            t.setTypeface(null, android.graphics.Typeface.BOLD);
            t.setPadding(dp(4), 0, dp(4), dp(4));
            card.addView(t);
        }
        parent.addView(card);
        return card;
    }

    private TextView label(LinearLayout parent, String s, float sizeSp, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sizeSp);
        t.setTextColor(color);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.setMargins(dp(4), dp(2), dp(4), dp(2));
        t.setLayoutParams(lp);
        parent.addView(t);
        return t;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        getWindow().setStatusBarColor(BG);
        getWindow().setNavigationBarColor(BG);
        prefs = getSharedPreferences("dit_remote", Context.MODE_PRIVATE);
        vibrator = (Vibrator) getSystemService(VIBRATOR_SERVICE);
        api = new DitApi();

        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(BG);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(0, dp(6), 0, dp(20));
        scroll.addView(root);
        setContentView(scroll);

        // Connection bar
        LinearLayout connCard = panel(root, "连接 Mac（与手机同一 Wi-Fi）");
        LinearLayout connRow1 = new LinearLayout(this);
        connRow1.setOrientation(LinearLayout.HORIZONTAL);
        connCard.addView(connRow1);
        ipInput = new EditText(this);
        ipInput.setHint("Mac IP，如 192.168.1.10");
        ipInput.setHintTextColor(SUB);
        ipInput.setTextColor(TEXT);
        ipInput.setSingleLine(true);
        ipInput.setInputType(InputType.TYPE_TEXT_VARIATION_URI);
        ipInput.setImeOptions(EditorInfo.IME_ACTION_NEXT);
        ipInput.setText(prefs.getString("ip", ""));
        ipInput.setBackground(roundBg(Color.rgb(38, 42, 52), 0, 8));
        ipInput.setPadding(dp(10), 0, dp(10), 0);
        LinearLayout.LayoutParams ipLp = new LinearLayout.LayoutParams(0, dp(48), 2.2f);
        ipLp.setMargins(dp(4), dp(2), dp(4), dp(4));
        ipInput.setLayoutParams(ipLp);
        connRow1.addView(ipInput);

        pinInput = new EditText(this);
        pinInput.setHint("6位PIN");
        pinInput.setHintTextColor(SUB);
        pinInput.setTextColor(TEXT);
        pinInput.setSingleLine(true);
        pinInput.setInputType(InputType.TYPE_CLASS_NUMBER);
        pinInput.setText(prefs.getString("pin", ""));
        pinInput.setBackground(roundBg(Color.rgb(38, 42, 52), 0, 8));
        pinInput.setPadding(dp(10), 0, dp(10), 0);
        LinearLayout.LayoutParams pinLp = new LinearLayout.LayoutParams(0, dp(48), 1f);
        pinLp.setMargins(dp(4), dp(2), dp(4), dp(4));
        pinInput.setLayoutParams(pinLp);
        connRow1.addView(pinInput);

        LinearLayout connRow2 = new LinearLayout(this);
        connRow2.setOrientation(LinearLayout.HORIZONTAL);
        connCard.addView(connRow2);
        connectBtn = makeBtn("连接", connRow2, 1.2f);
        findBtn = makeBtn("自动查找 Mac", connRow2, 1.4f);
        connectBtn.setOnClickListener(v -> toggleConnect());
        findBtn.setOnClickListener(v -> startFindMac());

        statusText = label(connCard, "未连接", 13, SUB);

        // Program banner
        LinearLayout pgmCard = panel(root, null);
        pgmCard.setBackground(roundBg(Color.rgb(34, 22, 24), RED, 14));
        bannerText = label(pgmCard, "PGM 未连接", 20, TEXT);
        bannerText.setTypeface(null, android.graphics.Typeface.BOLD);
        bannerText.setPadding(dp(10), dp(8), dp(10), dp(8));

        // Cut (single) section
        LinearLayout cutCard = panel(root, "音画联动切机（AFV 开启时同时切麦克风，0.5s 交叉叠化）");
        LinearLayout avRow = new LinearLayout(this);
        avRow.setOrientation(LinearLayout.HORIZONTAL);
        cutCard.addView(avRow);
        for (int i = 0; i < 3; i++) {
            final int idx = i;
            cutAvBtns[i] = makeBtn("CAM " + (i + 1) + "  [" + (i + 1) + "]", avRow, 1f);
            cutAvBtns[i].setHeight(dp(64));
            cutAvBtns[i].setOnClickListener(v -> sendKey(String.valueOf(idx + 1)));
        }

        LinearLayout cutCard2 = panel(root, "只切画面（保留当前声音混音）");
        LinearLayout picRow = new LinearLayout(this);
        picRow.setOrientation(LinearLayout.HORIZONTAL);
        cutCard2.addView(picRow);
        for (int i = 0; i < 3; i++) {
            final int idx = i;
            cutVideoBtns[i] = makeBtn("只切 CAM " + (i + 1) + "  [" + (i + 4) + "]", picRow, 1f);
            cutVideoBtns[i].setOnClickListener(v -> sendKey(String.valueOf(idx + 4)));
        }

        // Picture in picture
        LinearLayout pipCard = panel(root, "六组画中画（点击即切，声音跟随 AFV 设置）");
        LinearLayout pipRow1 = new LinearLayout(this);
        pipRow1.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout pipRow2 = new LinearLayout(this);
        pipRow2.setOrientation(LinearLayout.HORIZONTAL);
        pipCard.addView(pipRow1);
        pipCard.addView(pipRow2);
        for (int i = 0; i < 6; i++) {
            final int idx = i;
            String text = pipKeys[i] + " · " + (pipPairs[i][0] + 1) + "主" + (pipPairs[i][1] + 1) + "副";
            LinearLayout row = i < 3 ? pipRow1 : pipRow2;
            pipBtns[i] = makeBtn(text, row, 1f);
            pipBtns[i].setOnClickListener(v -> sendKey(pipKeys[idx]));
        }

        // Audio section
        LinearLayout audioCard = panel(root, "声音控制（AFV 跟随 / 静音 / 独听 / 推子）");
        LinearLayout afvRow = new LinearLayout(this);
        afvRow.setOrientation(LinearLayout.HORIZONTAL);
        audioCard.addView(afvRow);
        afvBtn = makeBtn("AFV 跟随", afvRow, 1.6f);
        afvBtn.setOnClickListener(v -> {
            boolean cur = lastState != null && lastState.optBoolean("afv", false);
            sendCmd(obj("cmd", "afv", "on", !cur), true);
        });
        bodyBtn = makeBtn("0 机身声", afvRow, 1f);
        bodyBtn.setOnClickListener(v -> sendCmd(obj("cmd", "body"), true));
        musicMuteBtn = makeBtn("音乐静音", afvRow, 1f);
        musicMuteBtn.setOnClickListener(v -> {
            boolean cur = lastState != null && lastState.optBoolean("musicMute", false);
            sendCmd(obj("cmd", "mute", "track", 4, "on", !cur), true);
        });

        String[] names = {"J · TX3/4", "K · TX1/2", "L · 手动麦", "P4 机身"};
        for (int i = 0; i < 4; i++) {
            final int idx = i;
            LinearLayout rowTop = new LinearLayout(this);
            rowTop.setOrientation(LinearLayout.HORIZONTAL);
            audioCard.addView(rowTop);
            TextView lbl = new TextView(this);
            lbl.setText(names[i]);
            lbl.setTextColor(TEXT);
            lbl.setTextSize(14);
            lbl.setGravity(android.view.Gravity.CENTER_VERTICAL);
            LinearLayout.LayoutParams llp = new LinearLayout.LayoutParams(0, dp(46), 1f);
            llp.setMargins(dp(6), dp(4), dp(4), 0);
            lbl.setLayoutParams(llp);
            rowTop.addView(lbl);
            levelLabels[i] = lbl;

            muteBtns[i] = makeBtn("静音", rowTop, 0);
            LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(dp(84), dp(44));
            mlp.setMargins(dp(4), dp(4), dp(4), dp(4));
            muteBtns[i].setLayoutParams(mlp);
            muteBtns[i].setOnClickListener(v -> {
                if (lastState == null) return;
                JSONArray m = lastState.optJSONArray("stripMute");
                boolean isMute = m != null && idx < m.length() && m.optBoolean(idx);
                sendCmd(obj("cmd", "mute", "track", idx, "on", !isMute), true);
            });
            soloBtns[i] = makeBtn("独听", rowTop, 0);
            LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(dp(84), dp(44));
            slp.setMargins(dp(4), dp(4), dp(4), dp(4));
            soloBtns[i].setLayoutParams(slp);
            soloBtns[i].setOnClickListener(v -> {
                if (lastState == null) return;
                JSONArray s = lastState.optJSONArray("stripSolo");
                boolean isSolo = s != null && idx < s.length() && s.optBoolean(idx);
                sendCmd(obj("cmd", "solo", "track", idx, "on", !isSolo), true);
            });

            LinearLayout meterRow = new LinearLayout(this);
            meterRow.setOrientation(LinearLayout.HORIZONTAL);
            LinearLayout.LayoutParams mrowlp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            mrowlp.setMargins(dp(6), 0, dp(6), 0);
            meterRow.setLayoutParams(mrowlp);
            meters[i] = new LevelMeterView(this);
            LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(dp(64), dp(8));
            vlp.setMargins(0, dp(5), dp(10), 0);
            meters[i].setLayoutParams(vlp);
            meterRow.addView(meters[i]);
            audioCard.addView(meterRow);

            SeekBar sb = new SeekBar(this);
            sb.setMax(720);
            sb.setProgress(600);
            sb.setLayoutParams(new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, dp(40)));
            final int trackIdx = i;
            sb.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
                @Override
                public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                    if (!fromUser) return;
                    double db = -60.0 + progress * 0.1;
                    levelLabels[trackIdx].setText(names[trackIdx] + "   " + fmtDb(db));
                    pendingLevels[trackIdx] = db;
                }

                @Override public void onStartTrackingTouch(SeekBar seekBar) { tracking[trackIdx] = true; }
                @Override public void onStopTrackingTouch(SeekBar seekBar) {
                    tracking[trackIdx] = false;
                    double db = -60.0 + seekBar.getProgress() * 0.1;
                    pendingLevels[trackIdx] = db;
                }
            });
            levelSeeks[i] = sb;
            audioCard.addView(sb);
        }

        LinearLayout masterRow = new LinearLayout(this);
        masterRow.setOrientation(LinearLayout.HORIZONTAL);
        audioCard.addView(masterRow);
        masterLabel = new TextView(this);
        masterLabel.setText("主混音");
        masterLabel.setTextColor(TEXT);
        masterLabel.setTextSize(14);
        masterLabel.setGravity(android.view.Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams mllp = new LinearLayout.LayoutParams(0, dp(46), 1f);
        mllp.setMargins(dp(6), dp(4), dp(4), dp(4));
        masterLabel.setLayoutParams(mllp);
        masterRow.addView(masterLabel);
        masterMeter = new LevelMeterView(this);
        LinearLayout.LayoutParams mmlp = new LinearLayout.LayoutParams(dp(96), dp(10));
        mmlp.setMargins(dp(8), dp(16), dp(12), 0);
        masterMeter.setLayoutParams(mmlp);
        masterRow.addView(masterMeter);

        masterSeek = new SeekBar(this);
        masterSeek.setMax(720);
        masterSeek.setProgress(570);
        masterSeek.setLayoutParams(new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(40)));
        masterSeek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                if (!fromUser) return;
                double db = -60.0 + progress * 0.1;
                masterLabel.setText("主混音   " + fmtDb(db));
                pendingMaster = db;
            }

            @Override public void onStartTrackingTouch(SeekBar seekBar) { masterTracking = true; }
            @Override public void onStopTrackingTouch(SeekBar seekBar) {
                masterTracking = false;
                pendingMaster = -60.0 + seekBar.getProgress() * 0.1;
            }
        });
        audioCard.addView(masterSeek);

        // Sources & output windows
        LinearLayout ioCard = panel(root, "机位电源与纯净输出窗口（供抖音直播伴侣 / OBS 采集）");
        for (int r = 0; r < 2; r++) {
            LinearLayout camRow = new LinearLayout(this);
            camRow.setOrientation(LinearLayout.HORIZONTAL);
            ioCard.addView(camRow);
            for (int c = 0; c < 2; c++) {
                final int slot = r * 2 + c;
                camToggleBtns[slot] = makeBtn("CAM " + (slot + 1) + " 启停", camRow, 1f);
                camToggleBtns[slot].setOnClickListener(v -> {
                    JSONArray run = lastState != null ? lastState.optJSONArray("slotRunning") : null;
                    boolean isRun = run != null && slot < run.length() && run.optBoolean(slot);
                    sendCmd(obj("cmd", "camera", "slot", slot, "on", !isRun), true);
                });
            }
        }
        LinearLayout winRow = new LinearLayout(this);
        winRow.setOrientation(LinearLayout.HORIZONTAL);
        ioCard.addView(winRow);
        winLandscapeBtn = makeBtn("横屏节目窗口", winRow, 1f);
        winPortraitBtn = makeBtn("竖屏节目窗口", winRow, 1f);
        winLandscapeBtn.setOnClickListener(v -> toggleWindow(4));
        winPortraitBtn.setOnClickListener(v -> toggleWindow(5));

        // Record
        LinearLayout recCard = panel(root, null);
        LinearLayout recRow = new LinearLayout(this);
        recRow.setOrientation(LinearLayout.HORIZONTAL);
        recCard.addView(recRow);
        recordBtn = makeBtn("● 开始录制", recRow, 1f);
        recordBtn.setHeight(dp(62));
        recordBtn.setOnClickListener(v -> toggleRecord());

        noticeText = label(root, "提示：手机需与 Mac 在同一 Wi-Fi 下；不要在 Mac 上通过 frp 转发 47832 端口。", 12, SUB);

        ui.postDelayed(levelFlushRunnable, 90);
        renderConnectionStatus();
        resetButtons();

        // Auto-connect if saved IP exists and user enabled auto-connect (always attempt on launch if saved)
        String savedIp = prefs.getString("ip", "");
        if (!savedIp.isEmpty() && !prefs.getString("pin", "").isEmpty()) {
            connectNow();
        }
    }

    private String fmtDb(double db) {
        return String.format(java.util.Locale.CHINA, "%.1f dB", db);
    }

    private String normalizeBaseUrl(String raw) {
        String s = raw.trim();
        if (s.isEmpty()) return "";
        if (!s.startsWith("http://") && !s.startsWith("https://")) s = "http://" + s;
        s = s.replaceAll("/+$", "");
        int afterScheme = s.indexOf("://") + 3;
        String rest = s.substring(afterScheme);
        if (!rest.contains(":")) s = s + ":47832";
        return s;
    }

    private void savePrefs() {
        prefs.edit()
                .putString("ip", ipInput.getText().toString().trim())
                .putString("pin", pinInput.getText().toString().trim())
                .apply();
    }

    private void toggleConnect() {
        if (connected) {
            connected = false;
            api.baseUrl = "";
            lastState = null;
            setStatus("已断开", SUB);
            renderConnectionStatus();
            resetButtons();
            ui.removeCallbacks(pollRunnable);
        } else {
            connectNow();
        }
    }

    private void connectNow() {
        String base = normalizeBaseUrl(ipInput.getText().toString());
        String pin = pinInput.getText().toString().trim();
        if (base.isEmpty() || pin.isEmpty()) {
            Toast.makeText(this, "请填写 Mac 地址和 6 位 PIN", Toast.LENGTH_SHORT).show();
            return;
        }
        ipInput.setText(base);
        savePrefs();
        connecting = true;
        renderConnectionStatus();
        setStatus("正在连接 " + base + " …", AMBER);
        api.baseUrl = base;
        api.pin = pin;
        api.fetchStatus(new DitApi.StatusCallback() {
            @Override
            public void onStatus(JSONObject json) {
                connecting = false;
                connected = true;
                failCount = 0;
                renderConnectionStatus();
                renderState(json);
                schedulePoll(350);
            }

            @Override
            public void onError(String message, boolean authError) {
                connecting = false;
                connected = false;
                renderConnectionStatus();
                setStatus("连接失败：" + message, RED);
            }
        });
    }

    private void startFindMac() {
        if (scanning) return;
        scanning = true;
        candidateFound = null;
        styleBtn(findBtn, BLUE, TEXT, "正在扫描局域网…");
        setStatus("正在扫描同一 Wi-Fi 下的 Mac（约 3–8 秒）…", AMBER);
        api.scanSubnets(47832, new DitApi.ScanCallback() {
            @Override
            public void onCandidate(String baseUrl) {
                candidateFound = baseUrl;
                ipInput.setText(baseUrl);
                String pin = pinInput.getText().toString().trim();
                if (!pin.isEmpty()) {
                    connectNow();
                }
            }

            @Override
            public void onDone(int testedCount, int foundCount) {
                scanning = false;
                styleBtn(findBtn, BTN, TEXT, "自动查找 Mac");
                if (candidateFound == null) {
                    setStatus("未自动找到 Mac：请确认 Mac 已在菜单栏「开启局域网遥控」，且与手机同一 Wi-Fi。也可手动填写 IP。", RED);
                } else if (pinInput.getText().toString().trim().isEmpty()) {
                    setStatus("已找到 Mac：" + candidateFound + "，请输入 Mac 菜单栏里的 6 位 PIN 后点「连接」。", GREEN);
                }
            }
        });
    }

    private void renderConnectionStatus() {
        if (connected) {
            styleBtn(connectBtn, GREEN, TEXT, "已连接 · 断开");
        } else if (connecting) {
            styleBtn(connectBtn, AMBER, TEXT, "连接中…");
        } else {
            styleBtn(connectBtn, BTN, TEXT, "连接");
        }
    }

    private void setStatus(String s, int color) {
        statusText.setText(s);
        statusText.setTextColor(color);
    }

    private void vibrate(int ms) {
        try {
            if (vibrator != null) vibrator.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE));
        } catch (Exception ignored) { }
    }

    private void sendKey(String key) {
        vibrate(18);
        sendCmd(obj("cmd", "key", "key", key), true);
    }

    private void toggleWindow(int index) {
        boolean open = false;
        if (lastState != null && lastState.optJSONArray("outputs") != null) {
            JSONArray o = lastState.optJSONArray("outputs");
            for (int i = 0; i < o.length(); i++) if (o.optInt(i) == index) open = true;
        }
        sendCmd(obj("cmd", "window", "index", index, "on", !open), true);
    }

    private void toggleRecord() {
        boolean rec = lastState != null && lastState.optBoolean("recording", false);
        if (rec) {
            new AlertDialog.Builder(this)
                    .setTitle("停止录制？")
                    .setMessage("确认停止当前 1080p MOV 录制？")
                    .setPositiveButton("停止录制", (d, w) -> {
                        vibrate(40);
                        sendCmd(obj("cmd", "record", "on", false), true);
                    })
                    .setNegativeButton("取消", null)
                    .show();
        } else {
            vibrate(30);
            sendCmd(obj("cmd", "record", "on", true), true);
        }
    }

    private void sendCmd(JSONObject body, boolean showErrorToast) {
        if (api.baseUrl.isEmpty()) {
            if (showErrorToast) Toast.makeText(this, "请先连接 Mac", Toast.LENGTH_SHORT).show();
            return;
        }
        api.sendCommand(body, new DitApi.StatusCallback() {
            @Override
            public void onStatus(JSONObject json) {
                if (!connected) {
                    connected = true;
                    renderConnectionStatus();
                }
                failCount = 0;
                renderState(json);
            }

            @Override
            public void onError(String message, boolean authError) {
                if (showErrorToast) {
                    Toast.makeText(MainActivity.this, message, Toast.LENGTH_SHORT).show();
                }
                if (authError) {
                    connected = false;
                    renderConnectionStatus();
                    setStatus(message, RED);
                }
            }
        });
    }

    private void resetButtons() {
        for (int i = 0; i < 3; i++) {
            styleBtn(cutAvBtns[i], BTN, TEXT, "CAM " + (i + 1) + "  [" + (i + 1) + "]");
            styleBtn(cutVideoBtns[i], BTN, TEXT, "只切 CAM " + (i + 1) + "  [" + (i + 4) + "]");
        }
        for (int i = 0; i < 6; i++) {
            styleBtn(pipBtns[i], BTN, TEXT, pipKeys[i] + " · " + (pipPairs[i][0] + 1) + "主" + (pipPairs[i][1] + 1) + "副");
        }
        for (int i = 0; i < 4; i++) {
            styleBtn(muteBtns[i], BTN, TEXT, "静音");
            styleBtn(soloBtns[i], BTN, TEXT, "独听");
        }
        styleBtn(afvBtn, BTN, TEXT, "AFV 跟随");
        styleBtn(musicMuteBtn, BTN, TEXT, "音乐静音");
        styleBtn(winLandscapeBtn, BTN, TEXT, "横屏节目窗口");
        styleBtn(winPortraitBtn, BTN, TEXT, "竖屏节目窗口");
        styleBtn(recordBtn, BTN, TEXT, "● 开始录制");
    }

    private String slotLabel(JSONObject s, int i) {
        JSONArray names = s.optJSONArray("slotNames");
        String name = names != null && i < names.length() ? names.optString(i) : "";
        if (name.isEmpty()) return "CAM " + (i + 1);
        return "CAM " + (i + 1);
    }

    private void renderState(JSONObject s) {
        if (s == null) return;
        lastState = s;
        String layout = s.optString("layout", "single");
        int primary = s.optInt("primary", 0);
        int inset = s.optInt("inset", 1);
        boolean rec = s.optBoolean("recording", false);
        double fps = s.optDouble("programFps", 0);

        String pgmDesc = layout.equals("inset")
                ? "画中画 " + (primary + 1) + "主 / " + (inset + 1) + "副"
                : "机位 " + (primary + 1);
        bannerText.setText("PGM  " + pgmDesc + (rec ? "    ● REC 录制中" : "") + String.format(java.util.Locale.CHINA, "    %.1f fps", fps));
        ((LinearLayout) bannerText.getParent()).setBackground(roundBg(rec ? Color.rgb(58, 22, 22) : Color.rgb(32, 24, 26), rec ? RED : RED, 14));

        for (int i = 0; i < 3; i++) {
            boolean isPrimary = primary == i && (layout.equals("single") || layout.equals("inset"));
            styleBtn(cutAvBtns[i], (layout.equals("single") && primary == i) ? RED : (isPrimary ? DIM_RED : BTN), TEXT, "CAM " + (i + 1) + "  [" + (i + 1) + "]");
            styleBtn(cutVideoBtns[i], (layout.equals("single") && primary == i) ? RED : BTN, TEXT, "只切 CAM " + (i + 1) + "  [" + (i + 4) + "]");
        }

        for (int i = 0; i < 6; i++) {
            boolean active = layout.equals("inset") && primary == pipPairs[i][0] && inset == pipPairs[i][1];
            styleBtn(pipBtns[i], active ? BLUE : BTN, TEXT, pipKeys[i] + " · " + (pipPairs[i][0] + 1) + "主" + (pipPairs[i][1] + 1) + "副");
        }

        boolean afv = s.optBoolean("afv", false);
        styleBtn(afvBtn, afv ? GREEN : BTN, TEXT, afv ? "AFV 跟随：开" : "AFV 跟随：关");
        boolean musicMute = s.optBoolean("musicMute", false);
        styleBtn(musicMuteBtn, musicMute ? DIM_RED : BTN, TEXT, musicMute ? "音乐已静音" : "音乐静音");

        JSONArray mute = s.optJSONArray("stripMute");
        JSONArray solo = s.optJSONArray("stripSolo");
        JSONArray removed = s.optJSONArray("stripRemoved");
        JSONArray levels = s.optJSONArray("stripLevels");
        JSONArray meterArr = s.optJSONArray("meters");
        String[] baseNames = {"J · TX3/4", "K · TX1/2", "L · 手动麦", "P4 机身"};
        for (int i = 0; i < 4; i++) {
            boolean m = mute != null && i < mute.length() && mute.optBoolean(i);
            boolean sl = solo != null && i < solo.length() && solo.optBoolean(i);
            boolean rm = removed != null && i < removed.length() && removed.optBoolean(i);
            double lv = levels != null && i < levels.length() ? levels.optDouble(i) : 0;
            styleBtn(muteBtns[i], m ? DIM_RED : BTN, m ? Color.rgb(255, 170, 160) : TEXT, m ? "已静音" : "静音");
            styleBtn(soloBtns[i], sl ? AMBER : BTN, TEXT, sl ? "独听中" : "独听");
            levelLabels[i].setText(baseNames[i] + (rm ? "（已移除）" : "") + "   " + fmtDb(lv));
            if (!tracking[i]) {
                int prog = (int) Math.round((lv + 60) * 10);
                levelSeeks[i].setProgress(Math.max(0, Math.min(720, prog)));
            }
            if (meterArr != null && i < meterArr.length()) {
                meters[i].setPeak((float) meterArr.optDouble(i, 0));
            }
        }
        masterLabel.setText("主混音   " + fmtDb(s.optDouble("master", -3)));
        if (!masterTracking) {
            int prog = (int) Math.round((s.optDouble("master", -3) + 60) * 10);
            masterSeek.setProgress(Math.max(0, Math.min(720, prog)));
        }
        JSONArray masterMeterArr = s.optJSONArray("masterMeter");
        if (masterMeterArr != null && masterMeterArr.length() > 0) {
            masterMeter.setPeak((float) masterMeterArr.optDouble(0));
        }

        JSONArray slotRun = s.optJSONArray("slotRunning");
        for (int i = 0; i < 4; i++) {
            boolean r = slotRun != null && i < slotRun.length() && slotRun.optBoolean(i);
            styleBtn(camToggleBtns[i], r ? Color.rgb(36, 70, 54) : BTN, TEXT, "CAM " + (i + 1) + (r ? " 在线 · 点击停止" : " 离线 · 点击启动"));
        }

        JSONArray outs = s.optJSONArray("outputs");
        boolean win4 = false, win5 = false;
        if (outs != null) {
            for (int i = 0; i < outs.length(); i++) {
                if (outs.optInt(i) == 4) win4 = true;
                if (outs.optInt(i) == 5) win5 = true;
            }
        }
        styleBtn(winLandscapeBtn, win4 ? BLUE : BTN, TEXT, win4 ? "横屏节目窗口：已开" : "横屏节目窗口：关");
        styleBtn(winPortraitBtn, win5 ? BLUE : BTN, TEXT, win5 ? "竖屏节目窗口：已开" : "竖屏节目窗口：关");

        styleBtn(recordBtn, rec ? RED : Color.rgb(40, 78, 52), TEXT, rec ? "■ 停止录制（点击需确认）" : "● 开始录制");
        setStatus("已连接 · " + (s.optBoolean("locked", false) ? "机位已锁定" : "可调度") + " · " + slotLabel(s, primary), GREEN);
        noticeText.setText("Mac 状态：" + s.optString("notice", ""));
    }

    @Override
    protected void onDestroy() {
        ui.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
