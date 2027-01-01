package com.wmm.ncremote;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.Manifest;
import android.content.pm.PackageManager;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.graphics.drawable.Icon;
import android.content.Intent;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.LruCache;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;

import org.json.JSONArray;
import org.json.JSONObject;
import org.json.JSONException;

import java.io.*;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * 潇潇乐 Android 遥控端：直接对接现有 server.py，不依赖 iOS。
 */
public class MainActivity extends Activity {
    static final int COLOR_BG = 0xFF120D22;
    static final int COLOR_TEXT = 0xFFFFFFFF;
    static final int COLOR_MUTED = 0xB3FFFFFF;
    static final int COLOR_PINK = 0xFFFF4D7D;
    static final String PREFS = "ncr_android";
    static final String KEY_BASE = "base";
    static final String KEY_TOKEN = "token";
    static final String KEY_SESSION = "session";
    static final String KEY_ACCOUNT_BASE = "account_base";
    static final String KEY_DEVICE_ID = "device_id";
    /// 设置页展示用：当前设备名 / 设备类型 / GitHub 账号名（都从账号中心带下来，不用手填）
    static final String KEY_DEVICE_NAME = "device_name";
    static final String KEY_DEVICE_TYPE = "device_type";
    static final String KEY_LOGIN = "login";
    /// 账号中心固定地址：所有端登录后都从这里取设备列表
    static final String DEFAULT_ACCOUNT_BASE = "https://xiaolongmusic.xlcreation.cn";

    SharedPreferences prefs;
    Handler ui = new Handler(Looper.getMainLooper());
    ExecutorService pool = Executors.newFixedThreadPool(4);
    Api api;
    State state = new State();
    long stateAt = System.currentTimeMillis();
    int lastRev = -1;
    boolean polling = false, stateBusy = false, destroyed = false;
    boolean seekingHome, seekingPlayer, volumeDragging;
    long volumeHoldUntil = 0;
    long modePendingUntil = 0;

    FrameLayout root, contentArea, playerOverlay;
    LinearLayout homePage, searchPage, libraryPage, bottomNav, miniPlayer;
    PlayerBackgroundView mainBg;
    ImageView wallpaperView;
    CoverView miniCover;
    TextView miniTitle, miniArtist;
    ImageButton miniPlay, miniNext;
    FrameLayout playerContent;
    FrameLayout pPlayerPage, pLyricsPage, pQueuePage;
    PlayerBackgroundView playerBg;

    // Android 系统媒体控制（锁屏 / 通知中心 / 耳机按键）
    MediaSession mediaSession;
    NotificationManager notificationManager;
    static MainActivity mediaHost;
    String mediaCover = "";
    Bitmap mediaArt;
    String mediaKey = "";
    long mediaPushAt = 0;

    // home
    CoverView homeCover;
    TextView homeTitle, homeArtist, homeStatus, homeTime, homeRemain, homeModeLabel;
    ImageButton homeModeBtn;
    SeekBar homeSeek, homeVolume;
    ImageButton homePlay, homePrev, homeNext, homeLike, homeSettings, homeMute;

    // player common
    CoverView pCover, pMiniCover, lMiniCover, qMiniCover;
    TextView pTitle, pArtist, pMiniTitle, pMiniArtist, lMiniTitle, lMiniArtist, qMiniTitle, qMiniArtist;
    TextView pMiniLike, lMiniLike, qMiniLike;
    TextView pTime, pRemain, pVolumeLabel;
    SeekBar pSeek, pVolume;
    ImageButton pPlay, pPrev, pNext, pLike, pMute;
    TextView pModeLabel;
    ImageButton dockLyrics, dockCover, dockQueue;
    LinearLayout modeRow, lyricLines, queueList;
    ScrollView lyricScroll, queueScroll;
    TextView queueTitle, queueCount, lyricEmpty, queueEmpty;
    int activeLyric = -1;
    int builtLyricsRev = -1;
    String builtQueueKey = "";

    // search
    EditText searchInput;
    ListView searchList;
    TextView searchEmpty;
    List<SearchItem> searchItems = new ArrayList<>();
    SearchAdapter searchAdapter;

    // library
    ListView libraryList;
    TextView libraryStatus;
    List<TrackItem> tracks = new ArrayList<>();
    String tracksKey = "";
    TrackAdapter trackAdapter;

    // mode
    String mode = "list";
    String modeDesired = null;
    boolean modeBusy = false;

    static class Lyric { double time; String text = ""; }
    static class State {
        String song = "", artist = "", cover = "", mode = "list";
        double current = 0, total = 0, volume = 50;
        boolean playing = false, connected = false, loading = false, muted = false, liked = false;
        int lyricsRev = -1;
        List<Lyric> lyrics = new ArrayList<>();
        boolean hasLyrics = false;
    }
    static class SearchItem {
        int i; String id = "", title = "", artist = "", dur = "", cover = "";
        boolean vip;
    }
    static class TrackItem {
        int i; String title = "", artist = "", dur = "", cover = "";
    }

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Window w = getWindow();
        w.setStatusBarColor(Color.TRANSPARENT);
        w.setNavigationBarColor(0xFF101018);
        w.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            w.setDecorFitsSystemWindows(false);
        } else {
            w.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
        }

        prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        mediaHost = this;
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1001);
        }
        rebuildApi();
        buildUi();
        initMediaSession();
        stateAt = System.currentTimeMillis();
        startPolling();
        handleAuthCallback(getIntent());
        if (TextUtils.isEmpty(prefs.getString(KEY_BASE, ""))
                || (TextUtils.isEmpty(prefs.getString(KEY_SESSION, "")) && TextUtils.isEmpty(prefs.getString(KEY_TOKEN, "")))) {
            ui.postDelayed(this::showSettings, 500);
        }
        // 已登录就自动从账号中心同步一次设备，省掉手填地址
        if (!TextUtils.isEmpty(prefs.getString(KEY_SESSION, ""))) loadDevicesAsync();
        // 每次启动顺带查一次更新（6 小时内不重复查）
        ui.postDelayed(() -> checkUpdate(false), 3000);
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleAuthCallback(intent);
    }

    /// 浏览器在 GitHub 授权后回到 ncremote://auth/callback?token=...。
    void handleAuthCallback(Intent intent) {
        if (intent == null || intent.getData() == null) return;
        Uri data = intent.getData();
        if (!"ncremote".equals(data.getScheme())) return;
        String token = data.getQueryParameter("token");
        String err = data.getQueryParameter("error");
        if (!TextUtils.isEmpty(err)) { toast("GitHub 登录失败: " + err); return; }
        if (TextUtils.isEmpty(token)) return;
        String base = accountBase();
        prefs.edit().putString(KEY_SESSION, token).remove(KEY_TOKEN).putString(KEY_ACCOUNT_BASE, base).apply();
        rebuildApi(); lastRev = -1; state = new State(); stateAt = System.currentTimeMillis();
        modeDesired = null; modeBusy = false;
        startPolling();
        render();
        loadDevicesAsync();
        toast("GitHub 登录成功，正在同步设备");

    }

    void startGithubLogin() {
        String b = accountBase();
        prefs.edit().putString(KEY_ACCOUNT_BASE, b).apply();
        try {
            Uri uri = Uri.parse(b + "/auth/github?redirect_uri=" + Uri.encode("ncremote://auth/callback"));
            startActivity(new Intent(Intent.ACTION_VIEW, uri));
        } catch (Exception e) { toast("无法打开浏览器: " + e.getMessage()); }
    }

    /// 账号中心地址：没设置过就用默认域名
    String accountBase() {
        String a = prefs.getString(KEY_ACCOUNT_BASE, "").trim();
        if (a.isEmpty()) {
            a = DEFAULT_ACCOUNT_BASE;
            prefs.edit().putString(KEY_ACCOUNT_BASE, a).apply();
        }
        return a.endsWith("/") ? a.substring(0, a.length() - 1) : a;
    }

    static String typeLabel(JSONObject x) {
        String label = x.optString("type_label", "");
        if (!label.isEmpty()) return label;
        switch (x.optString("device_type", "").toLowerCase(Locale.ROOT)) {
            case "windows": return "Windows 电脑";
            case "mac": case "macos": return "Mac";
            case "ios": return "iPhone / iPad";
            case "android": return "安卓手机";
            case "watch": return "手表";
            case "linux": return "Linux";
            default: return "设备";
        }
    }

    /// 设备摘要：给设置页和右上角提示用
    String deviceSummary() {
        if (TextUtils.isEmpty(prefs.getString(KEY_SESSION, ""))) {
            return "未填任何地址：点下面 GitHub 登录，登录后自动带出账号下所有设备";
        }
        String base = prefs.getString(KEY_BASE, "").trim();
        String id = prefs.getString(KEY_DEVICE_ID, "").trim();
        if (base.isEmpty()) return "已登录 GitHub，正在同步设备列表…";
        return "当前设备 id=" + (id.isEmpty() ? "-" : id) + " · " + base;
    }


    void logoutGithub() {
        String oldBase = prefs.getString(KEY_BASE, "").trim();
        String oldSession = prefs.getString(KEY_SESSION, "").trim();
        prefs.edit().remove(KEY_SESSION).remove(KEY_TOKEN).apply();
        rebuildApi(); lastRev = -1; state = new State(); stateAt = System.currentTimeMillis();
        render();
        if (!oldBase.isEmpty() && !oldSession.isEmpty()) {
            new Thread(() -> { try { new Api(oldBase, "", oldSession).post("/auth/logout", new JSONObject()); } catch (Exception ignored) {} }).start();
        }
        toast("已退出 GitHub 登录");
    }

    /// 拉账号下设备：优先沿用当前选中设备（只刷新它变动的公网地址），
    /// 否则取列表第一台（服务端已按「在线优先 → 设备类型」排好）。
    void loadDevicesAsync() {
        final String account = accountBase();
        final String session = prefs.getString(KEY_SESSION, "").trim();
        if (session.isEmpty()) return;
        final String selectedId = prefs.getString(KEY_DEVICE_ID, "");
        pool.execute(() -> {
            try {
                JSONObject raw = new Api(account, "", session).devicesRaw();
                JSONArray arr = raw.optJSONArray("devices");
                if (arr == null || arr.length() == 0) return;
                JSONObject user = raw.optJSONObject("user");
                final String login = user == null ? "" : user.optString("github_login", "");
                if (!login.isEmpty()) prefs.edit().putString(KEY_LOGIN, login).apply();
                JSONObject target = null;
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject x = arr.optJSONObject(i);
                    if (x == null) continue;
                    if (target == null) target = x;
                    if (!selectedId.isEmpty() && selectedId.equals(x.optString("id", ""))) { target = x; break; }
                }
                if (target == null) return;
                final JSONObject chosen = target;
                String b = chosen.optString("base_url", "").trim();
                String tok = chosen.optString("token", "").trim();
                String mode = chosen.optString("auth_mode", "session");
                String id = chosen.optString("id", "");
                if (b.isEmpty()) return;
                boolean changed = !b.equals(prefs.getString(KEY_BASE, ""))
                        || !id.equals(prefs.getString(KEY_DEVICE_ID, ""));
                prefs.edit().putString(KEY_BASE, b)
                        .putString(KEY_TOKEN, "token".equals(mode) ? tok : "")
                        .putString(KEY_DEVICE_ID, id)
                        .putString(KEY_DEVICE_NAME, chosen.optString("name", ""))
                        .putString(KEY_DEVICE_TYPE, typeLabel(chosen))
                        .apply();
                ui.post(() -> {
                    rebuildApi(); lastRev = -1;
                    if (changed) { state = new State(); stateAt = System.currentTimeMillis(); }
                    render();
                    if (changed) toast("已自动连接 " + chosen.optString("name", "设备"));
                });
            } catch (Exception ignored) {}
        });
    }

    /// 手机端给设备改名：和电脑端共用同一个名字
    void renameDeviceAsync(String deviceId, String name) {
        final String account = accountBase();
        final String session = prefs.getString(KEY_SESSION, "").trim();
        if (session.isEmpty()) { toast("请先登录 GitHub"); return; }
        final String n = name == null ? "" : name.trim();
        if (n.isEmpty()) { toast("设备名不能为空"); return; }
        if (n.length() > 32) { toast("设备名最多 32 个字符"); return; }
        pool.execute(() -> {
            try {
                Integer id = Integer.parseInt(deviceId);
                new Api(account, "", session).send("/api/devices/rename",
                        Api.json("device_id", id, "name", n));
                ui.post(() -> { toast("名字已保存"); loadDevicesAsync(); });
            } catch (Exception e) {
                ui.post(() -> toast("改名失败: " + e.getMessage()));
            }
        });
    }

    /// 改名弹窗：默认填当前设备名字
    void showRenameDialog(String deviceId, String currentName) {
        EditText input = new EditText(this);
        input.setHint("设备名（最多 32 字）");
        input.setText(currentName == null ? "" : currentName);
        input.setSingleLine(true);
        input.setTextColor(0xFFFFFFFF);
        input.setHintTextColor(0xFF888888);
        new AlertDialog.Builder(this).setTitle("给这台设备改个名字")
                .setView(input)
                .setPositiveButton("保存", (dialog, which) -> renameDeviceAsync(deviceId, input.getText().toString()))
                .setNegativeButton("取消", null).show();
    }

    void showDevicePicker() {
        final String account = accountBase();
        final String session = prefs.getString(KEY_SESSION, "").trim();
        if (session.isEmpty()) { showSettings(); return; }
        final String selectedId = prefs.getString(KEY_DEVICE_ID, "");
        pool.execute(() -> {
            try {
                JSONArray arr = new Api(account, "", session).devices();
                int n = arr == null ? 0 : arr.length();
                if (n == 0) { ui.post(() -> toast("账号下还没有设备，先在电脑端打开公网遥控")); return; }
                final String[] labels = new String[n];
                final JSONObject[] rows = new JSONObject[n];
                for (int i = 0; i < n; i++) {
                    JSONObject x = arr.optJSONObject(i);
                    if (x == null) { labels[i] = "设备"; continue; }
                    rows[i] = x;
                    labels[i] = typeLabel(x) + " · " + x.optString("name", "设备")
                            + (x.optBoolean("online", false) ? "（在线）" : "（离线）") + "\n"
                            + x.optString("base_url", "");
                }
                ui.post(() -> {
                    AlertDialog.Builder b = new AlertDialog.Builder(MainActivity.this)
                            .setTitle("我的设备")
                            .setItems(labels, (dialog, which) -> {
                                JSONObject x = rows[which];
                                if (x == null) return;
                                String url = x.optString("base_url", "");
                                String tok = x.optString("token", "");
                                String mode = x.optString("auth_mode", "session");
                                prefs.edit().putString(KEY_BASE, url)
                                        .putString(KEY_TOKEN, "token".equals(mode) ? tok : "")
                                        .putString(KEY_DEVICE_ID, x.optString("id", ""))
                                        .putString(KEY_DEVICE_NAME, x.optString("name", ""))
                                        .putString(KEY_DEVICE_TYPE, typeLabel(x)).apply();
                                rebuildApi(); lastRev = -1; state = new State();
                                stateAt = System.currentTimeMillis(); modeDesired = null; modeBusy = false;
                                render(); toast("已切换到 " + x.optString("name", "设备"));
                            })
                            .setNeutralButton("给设备改名", (dialog, which) -> {
                                JSONObject cur = null;
                                for (int i = 0; i < rows.length; i++) {
                                    if (rows[i] == null) continue;
                                    if (cur == null) cur = rows[i];
                                    if (!selectedId.isEmpty() && selectedId.equals(rows[i].optString("id", ""))) { cur = rows[i]; break; }
                                }
                                if (cur == null) { toast("没有可改名的设备"); return; }
                                showRenameDialog(cur.optString("id", ""), cur.optString("name", ""));
                            })
                            .setNegativeButton("取消", null);
                    b.show();
                });
            } catch (Exception e) { ui.post(() -> toast("设备列表失败: " + e.getMessage())); }
        });
    }

    void rebuildApi() {
        String base = prefs.getString(KEY_BASE, "").trim();
        String token = prefs.getString(KEY_TOKEN, "").trim();
        String session = prefs.getString(KEY_SESSION, "").trim();
        api = (base.isEmpty() || (session.isEmpty() && token.isEmpty())) ? null : new Api(base, token, session);
        if (base.isEmpty()) state.connected = false;
    }

    @Override protected void onResume() { super.onResume(); startPolling(); }
    @Override protected void onPause() { super.onPause(); }
    @Override protected void onDestroy() {
        destroyed = true; polling = false;
        if (mediaHost == this) mediaHost = null;
        if (mediaSession != null) { mediaSession.setActive(false); mediaSession.release(); mediaSession = null; }
        ui.removeCallbacksAndMessages(null);
        pool.shutdownNow();
        super.onDestroy();
    }

    // ====================== UI ======================

    int dp(float v) { return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics()); }
    int sp(float v) { return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, v, getResources().getDisplayMetrics()); }

    TextView tv(String text, float size, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(text); t.setTextSize(size); t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
        return t;
    }

    GradientDrawable rounded(int fill, int stroke, float radius) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(fill);
        if (stroke != 0) g.setStroke(dp(1), stroke);
        g.setCornerRadius(dp(radius));
        return g;
    }

    GradientDrawable pill(int fill, int stroke) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(fill);
        if (stroke != 0) g.setStroke(dp(1), stroke);
        g.setCornerRadius(dp(999));
        return g;
    }

    ImageButton iconBtn(int res, int size, int tint, int fill) {
        ImageButton b = new ImageButton(this);
        b.setImageResource(res);
        b.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        b.setPadding(dp(size * 0.26f), dp(size * 0.26f), dp(size * 0.26f), dp(size * 0.26f));
        b.setBackground(pill(fill, 0x55FFFFFF));
        b.setColorFilter(tint);
        b.setLayoutParams(new LinearLayout.LayoutParams(dp(size), dp(size)));
        return b;
    }

    TextView textBtn(String text, float size, int fill, int color) {
        TextView b = tv(text, size, color, true);
        b.setGravity(Gravity.CENTER);
        b.setBackground(pill(fill, 0x44FFFFFF));
        b.setPadding(dp(12), dp(8), dp(12), dp(8));
        b.setClickable(true); b.setFocusable(true);
        return b;
    }

    void buildUi() {
        root = new FrameLayout(this);
        root.setBackgroundColor(COLOR_BG);

        mainBg = new PlayerBackgroundView(this);
        root.addView(mainBg, new FrameLayout.LayoutParams(-1, -1));
        wallpaperView = new ImageView(this);
        wallpaperView.setScaleType(ImageView.ScaleType.CENTER_CROP);
        wallpaperView.setAlpha(0.55f);
        wallpaperView.setVisibility(View.GONE);
        root.addView(wallpaperView, new FrameLayout.LayoutParams(-1, -1));

        FrameLayout main = new FrameLayout(this);
        main.setBackgroundColor(Color.TRANSPARENT);
        root.addView(main, new FrameLayout.LayoutParams(-1, -1));

        contentArea = new FrameLayout(this);
        contentArea.setPadding(0, 0, 0, dp(186));
        main.addView(contentArea, new FrameLayout.LayoutParams(-1, -1));

        homePage = buildHomePage();
        searchPage = buildSearchPage();
        libraryPage = buildLibraryPage();
        contentArea.addView(homePage, new FrameLayout.LayoutParams(-1, -1));
        contentArea.addView(searchPage, new FrameLayout.LayoutParams(-1, -1));
        contentArea.addView(libraryPage, new FrameLayout.LayoutParams(-1, -1));

        bottomNav = new LinearLayout(this);
        bottomNav.setOrientation(LinearLayout.HORIZONTAL);
        bottomNav.setGravity(Gravity.CENTER);
        bottomNav.setPadding(dp(18), dp(9), dp(18), dp(12));
        bottomNav.setBackground(pill(0xB31B1828, 0x44FFFFFF));
        miniPlayer = buildMiniPlayer();
        FrameLayout.LayoutParams miniLp = new FrameLayout.LayoutParams(-1, dp(66));
        miniLp.gravity = Gravity.BOTTOM;
        miniLp.setMargins(dp(18), 0, dp(18), dp(102));
        main.addView(miniPlayer, miniLp);

        FrameLayout.LayoutParams navLp = new FrameLayout.LayoutParams(-1, dp(64));
        navLp.gravity = Gravity.BOTTOM;
        navLp.setMargins(dp(18), 0, dp(18), dp(28));
        main.addView(bottomNav, navLp);
        addNav("主页", 0);
        addNav("搜索", 1);
        addNav("资料库", 2);

        playerOverlay = buildPlayerOverlay();
        playerOverlay.setVisibility(View.GONE);
        root.addView(playerOverlay, new FrameLayout.LayoutParams(-1, -1));

        setContentView(root);
        loadWallpaper();
        showPage(0);
    }

    LinearLayout buildMiniPlayer() {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(dp(8), dp(8), dp(8), dp(8));
        card.setBackground(pill(0xCC151222, 0x44FFFFFF));
        card.setOnClickListener(v -> openPlayer());
        miniCover = new CoverView(this);
        miniCover.setOnClickListener(v -> openPlayer());
        card.addView(miniCover, new LinearLayout.LayoutParams(dp(48), dp(48)));
        LinearLayout text = new LinearLayout(this);
        text.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, -2, 1);
        tlp.leftMargin = dp(12);
        card.addView(text, tlp);
        miniTitle = tv("未在播放", 15, Color.WHITE, true);
        miniTitle.setSingleLine(true); miniTitle.setEllipsize(TextUtils.TruncateAt.END);
        miniArtist = tv("未连接", 11, COLOR_MUTED, false);
        miniArtist.setSingleLine(true); miniArtist.setEllipsize(TextUtils.TruncateAt.END);
        miniTitle.setOnClickListener(v -> openPlayer());
        miniArtist.setOnClickListener(v -> openPlayer());
        text.setOnClickListener(v -> openPlayer());
        text.addView(miniTitle); text.addView(miniArtist);
        miniPlay = iconBtn(R.drawable.ic_play, 44, Color.WHITE, 0x22FFFFFF);
        miniPlay.setOnClickListener(v -> togglePlay());
        card.addView(miniPlay);
        miniNext = iconBtn(R.drawable.ic_next, 44, Color.WHITE, 0x22FFFFFF);
        LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(dp(44), dp(44));
        nlp.leftMargin = dp(6);
        miniNext.setOnClickListener(v -> sendSimple("/api/next"));
        card.addView(miniNext, nlp);
        return card;
    }

    void addNav(String label, int index) {
        TextView t = tv(label, 13, index == 0 ? COLOR_PINK : 0xCCFFFFFF, true);
        t.setGravity(Gravity.CENTER);
        t.setLayoutParams(new LinearLayout.LayoutParams(0, -1, 1));
        t.setOnClickListener(v -> showPage(index));
        bottomNav.addView(t);
    }

    LinearLayout buildHomePage() {
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setBackgroundColor(Color.TRANSPARENT);

        ScrollView sv = new ScrollView(this);
        sv.setFillViewport(true);
        sv.setVerticalScrollBarEnabled(false);
        page.addView(sv, new LinearLayout.LayoutParams(-1, -1));

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(dp(22), dp(44), dp(22), dp(16));
        sv.addView(col, new ScrollView.LayoutParams(-1, -2));

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);
        TextView title = tv("正在播放", 30, COLOR_TEXT, true);
        top.addView(title, new LinearLayout.LayoutParams(0, -2, 1));
        homeSettings = iconBtn(R.drawable.ic_settings, 44, 0xFFFF6B8E, 0x33FFFFFF);
        homeSettings.setOnClickListener(v -> showSettings());
        top.addView(homeSettings);
        col.addView(top);

        homeCover = new CoverView(this);
        homeCover.setOnClickListener(v -> openPlayer());
        int hdp = (int)(getResources().getDisplayMetrics().heightPixels / getResources().getDisplayMetrics().density);
        int coverSize = Math.max(110, Math.min(170, hdp - 611));
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(dp(coverSize), dp(coverSize));
        clp.gravity = Gravity.CENTER_HORIZONTAL; clp.topMargin = dp(18);
        col.addView(homeCover, clp);

        homeTitle = tv("等待音乐播放…", 22, COLOR_TEXT, true);
        homeTitle.setGravity(Gravity.CENTER); homeTitle.setMaxLines(2); homeTitle.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(-1, -2); tlp.topMargin = dp(18); tlp.leftMargin = dp(18); tlp.rightMargin = dp(18);
        col.addView(homeTitle, tlp);
        homeArtist = tv("尚未连接", 15, COLOR_PINK, false);
        homeArtist.setGravity(Gravity.CENTER);
        col.addView(homeArtist, new LinearLayout.LayoutParams(-1, -2));

        homeSeek = new SeekBar(this);
        homeSeek.setMax(1000);
        homeSeek.setProgressTintList(android.content.res.ColorStateList.valueOf(COLOR_PINK));
        homeSeek.setThumbTintList(android.content.res.ColorStateList.valueOf(Color.WHITE));
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-1, dp(42)); slp.topMargin = dp(16);
        col.addView(homeSeek, slp);
        homeSeek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
                if (fromUser) { seekingHome = true; double sec = state.total * p / 1000.0; state.current = sec; stateAt = System.currentTimeMillis(); renderTimes(); }
            }
            public void onStartTrackingTouch(SeekBar s) { seekingHome = true; }
            public void onStopTrackingTouch(SeekBar s) { seekingHome = false; sendSeek(state.total * s.getProgress() / 1000.0); }
        });

        LinearLayout times = new LinearLayout(this);
        times.setOrientation(LinearLayout.HORIZONTAL);
        homeTime = tv("0:00", 12, 0xAAFFFFFF, false);
        homeRemain = tv("-0:00", 12, 0xAAFFFFFF, false);
        times.addView(homeTime, new LinearLayout.LayoutParams(0, -2, 1));
        times.addView(homeRemain, new LinearLayout.LayoutParams(-2, -2));
        col.addView(times);

        LinearLayout controls = new LinearLayout(this);
        controls.setOrientation(LinearLayout.HORIZONTAL); controls.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams ctlp = new LinearLayout.LayoutParams(-1, -2); ctlp.topMargin = dp(18);
        col.addView(controls, ctlp);
        homeModeBtn = iconBtn(R.drawable.ic_repeat, 44, COLOR_PINK, 0x33FFFFFF);
        homeModeBtn.setLayoutParams(new LinearLayout.LayoutParams(dp(44), dp(44)));
        homeModeBtn.setOnClickListener(v -> cycleMode());
        controls.addView(homeModeBtn);
        homePrev = iconBtn(R.drawable.ic_prev, 48, Color.WHITE, 0x33FFFFFF);
        homePrev.setOnClickListener(v -> sendSimple("/api/prev"));
        controls.addView(homePrev);
        homePlay = iconBtn(R.drawable.ic_play, 64, Color.WHITE, 0x44FFFFFF);
        homePlay.setOnClickListener(v -> togglePlay());
        controls.addView(homePlay);
        homeNext = iconBtn(R.drawable.ic_next, 48, Color.WHITE, 0x33FFFFFF);
        homeNext.setOnClickListener(v -> sendSimple("/api/next"));
        controls.addView(homeNext);
        homeLike = iconBtn(R.drawable.ic_star_outline, 48, 0xCCFFFFFF, 0x33FFFFFF);
        homeLike.setOnClickListener(v -> toggleLike());
        controls.addView(homeLike);
        homeModeLabel = tv("列表循环", 11, 0xB3FFFFFF, false);
        homeModeLabel.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams hmlp = new LinearLayout.LayoutParams(-1, -2); hmlp.topMargin = dp(2);
        col.addView(homeModeLabel, hmlp);

        LinearLayout volRow = new LinearLayout(this);
        volRow.setOrientation(LinearLayout.HORIZONTAL); volRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(-1, -2); vlp.topMargin = dp(16);
        col.addView(volRow, vlp);
        homeMute = iconBtn(R.drawable.ic_volume, 40, Color.WHITE, 0);
        homeMute.setOnClickListener(v -> toggleMute());
        volRow.addView(homeMute);
        homeVolume = new SeekBar(this); homeVolume.setMax(100);
        homeVolume.setProgressTintList(android.content.res.ColorStateList.valueOf(0xCCFFFFFF));
        homeVolume.setThumbTintList(android.content.res.ColorStateList.valueOf(Color.WHITE));
        volRow.addView(homeVolume, new LinearLayout.LayoutParams(0, dp(40), 1));
        TextView pct = tv("50", 12, 0xAAFFFFFF, false);
        pct.setGravity(Gravity.CENTER); pct.setLayoutParams(new LinearLayout.LayoutParams(dp(36), -2));
        volRow.addView(pct);
        homeVolume.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
                if (fromUser) { volumeDragging = true; state.volume = p; pct.setText(String.valueOf(p)); }
            }
            public void onStartTrackingTouch(SeekBar s) { volumeDragging = true; }
            public void onStopTrackingTouch(SeekBar s) { volumeDragging = false; sendVolume(s.getProgress()); }
        });

        homeStatus = tv("未连接", 12, 0x99FFFFFF, false);
        homeStatus.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams stlp = new LinearLayout.LayoutParams(-1, -2); stlp.topMargin = dp(18);
        col.addView(homeStatus, stlp);
        return page;
    }

    LinearLayout buildSearchPage() {
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setBackgroundColor(Color.TRANSPARENT);
        page.setPadding(dp(18), dp(52), dp(18), dp(28));
        page.addView(tv("搜索", 30, COLOR_TEXT, true));

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL); row.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, dp(52)); rlp.topMargin = dp(14);
        page.addView(row, rlp);
        searchInput = new EditText(this);
        searchInput.setHint("歌曲、歌手"); searchInput.setTextColor(Color.WHITE); searchInput.setHintTextColor(0x88FFFFFF);
        searchInput.setSingleLine(true); searchInput.setTextSize(16);
        searchInput.setBackground(rounded(0x33FFFFFF, 0, 18));
        searchInput.setPadding(dp(16), dp(8), dp(16), dp(8));
        searchInput.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
        searchInput.setOnEditorActionListener((v, actionId, event) -> { doSearch(); return true; });
        row.addView(searchInput, new LinearLayout.LayoutParams(0, -1, 1));
        ImageButton go = iconBtn(R.drawable.ic_search, 46, Color.WHITE, 0x44FFFFFF);
        go.setOnClickListener(v -> doSearch());
        LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(dp(46), dp(46)); glp.leftMargin = dp(8);
        row.addView(go, glp);

        searchEmpty = tv("输入歌名或歌手开始搜索", 14, 0x99FFFFFF, false);
        searchEmpty.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams elp = new LinearLayout.LayoutParams(-1, -2); elp.topMargin = dp(40);
        page.addView(searchEmpty, elp);

        searchList = new ListView(this);
        searchList.setDivider(null); searchList.setDividerHeight(0); searchList.setBackgroundColor(Color.TRANSPARENT);
        searchList.setPadding(0, dp(8), 0, 0); searchList.setClipToPadding(false);
        searchAdapter = new SearchAdapter();
        searchList.setAdapter(searchAdapter);
        searchList.setOnItemClickListener((parent, view, pos, id) -> {
            if (pos < 0 || pos >= searchItems.size()) return;
            SearchItem it = searchItems.get(pos);
            hideKeyboard();
            pool.execute(() -> {
                try { api.playIndex(it.i); ui.post(MainActivity.this::openPlayer); }
                catch (Exception e) { ui.post(() -> toast("播放失败: " + e.getMessage())); }
            });
        });
        page.addView(searchList, new LinearLayout.LayoutParams(-1, 0, 1));
        return page;
    }

    LinearLayout buildLibraryPage() {
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setBackgroundColor(Color.TRANSPARENT);
        page.setPadding(dp(18), dp(52), dp(18), dp(28));
        page.addView(tv("资料库", 30, COLOR_TEXT, true));

        LinearLayout btns = new LinearLayout(this);
        btns.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(-1, dp(44)); blp.topMargin = dp(14);
        page.addView(btns, blp);
        TextView daily = textBtn("每日推荐", 14, 0x33FFFFFF, COLOR_TEXT);
        daily.setLayoutParams(new LinearLayout.LayoutParams(0, -1, 1)); daily.setOnClickListener(v -> loadTracks("daily"));
        btns.addView(daily);
        TextView liked = textBtn("我喜欢的音乐", 14, 0x33FFFFFF, COLOR_TEXT);
        LinearLayout.LayoutParams l2 = new LinearLayout.LayoutParams(0, -1, 1); l2.leftMargin = dp(10);
        liked.setLayoutParams(l2); liked.setOnClickListener(v -> loadTracks("liked"));
        btns.addView(liked);

        libraryStatus = tv("选择歌单读取曲目", 13, 0x99FFFFFF, false);
        libraryStatus.setPadding(dp(4), dp(14), 0, dp(6));
        page.addView(libraryStatus);

        libraryList = new ListView(this);
        libraryList.setDivider(null); libraryList.setDividerHeight(0); libraryList.setBackgroundColor(Color.TRANSPARENT);
        trackAdapter = new TrackAdapter();
        libraryList.setAdapter(trackAdapter);
        libraryList.setOnItemClickListener((parent, view, pos, id) -> {
            if (pos < 0 || pos >= tracks.size() || tracksKey.isEmpty()) return;
            TrackItem it = tracks.get(pos);
            String key = tracksKey;
            pool.execute(() -> {
                try { api.playTrack(key, it.i, it.title, it.artist); ui.post(MainActivity.this::openPlayer); }
                catch (Exception e) { ui.post(() -> toast("播放失败: " + e.getMessage())); }
            });
        });
        page.addView(libraryList, new LinearLayout.LayoutParams(-1, 0, 1));
        return page;
    }

    FrameLayout buildPlayerOverlay() {
        FrameLayout overlay = new FrameLayout(this);
        playerBg = new PlayerBackgroundView(this);
        overlay.addView(playerBg, new FrameLayout.LayoutParams(-1, -1));

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(dp(22), dp(50), dp(22), dp(18));
        overlay.addView(col, new FrameLayout.LayoutParams(-1, -1));

        LinearLayout top = new LinearLayout(this);
        top.setOrientation(LinearLayout.HORIZONTAL); top.setGravity(Gravity.CENTER_VERTICAL);
        ImageButton close = iconBtn(R.drawable.ic_chevron_down, 44, Color.WHITE, 0x33FFFFFF);
        close.setLayoutParams(new LinearLayout.LayoutParams(dp(44), dp(44)));
        close.setOnClickListener(v -> closePlayer());
        top.addView(close);
        LinearLayout mid = new LinearLayout(this); mid.setOrientation(LinearLayout.VERTICAL); mid.setGravity(Gravity.CENTER);
        mid.addView(tv("正在播放", 15, Color.WHITE, true));
        mid.addView(tv("潇潇乐", 11, COLOR_MUTED, false));
        top.addView(mid, new LinearLayout.LayoutParams(0, -2, 1));
        top.addView(new View(this), new LinearLayout.LayoutParams(dp(48), dp(48)));
        col.addView(top);

        playerContent = new FrameLayout(this);
        LinearLayout.LayoutParams pclp = new LinearLayout.LayoutParams(-1, 0, 1);
        col.addView(playerContent, pclp);

        pPlayerPage = new FrameLayout(this);
        pLyricsPage = new FrameLayout(this);
        pQueuePage = new FrameLayout(this);
        playerContent.addView(pPlayerPage, new FrameLayout.LayoutParams(-1, -1));
        playerContent.addView(pLyricsPage, new FrameLayout.LayoutParams(-1, -1));
        playerContent.addView(pQueuePage, new FrameLayout.LayoutParams(-1, -1));
        buildPlayerPage();
        buildLyricsPage();
        buildQueuePage();

        // fixed bottom: progress, time, transport, volume, dock
        pSeek = new SeekBar(this); pSeek.setMax(1000);
        pSeek.setProgressTintList(android.content.res.ColorStateList.valueOf(COLOR_PINK));
        pSeek.setThumbTintList(android.content.res.ColorStateList.valueOf(Color.WHITE));
        col.addView(pSeek, new LinearLayout.LayoutParams(-1, dp(40)));
        pSeek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
                if (fromUser) { seekingPlayer = true; state.current = state.total * p / 1000.0; stateAt = System.currentTimeMillis(); renderTimes(); }
            }
            public void onStartTrackingTouch(SeekBar s) { seekingPlayer = true; }
            public void onStopTrackingTouch(SeekBar s) { seekingPlayer = false; sendSeek(state.total * s.getProgress() / 1000.0); }
        });
        LinearLayout pt = new LinearLayout(this); pt.setOrientation(LinearLayout.HORIZONTAL);
        pTime = tv("0:00", 12, 0xAAFFFFFF, false);
        pRemain = tv("-0:00", 12, 0xAAFFFFFF, false);
        pt.addView(pTime, new LinearLayout.LayoutParams(0, -2, 1));
        pt.addView(pRemain, new LinearLayout.LayoutParams(-2, -2));
        col.addView(pt);

        LinearLayout transport = new LinearLayout(this);
        transport.setOrientation(LinearLayout.HORIZONTAL); transport.setGravity(Gravity.CENTER);
        pPrev = iconBtn(R.drawable.ic_prev, 52, Color.WHITE, 0x22FFFFFF);
        pPrev.setOnClickListener(v -> sendSimple("/api/prev"));
        transport.addView(pPrev);
        pPlay = iconBtn(R.drawable.ic_play, 68, Color.WHITE, 0x3DFFFFFF);
        pPlay.setOnClickListener(v -> togglePlay());
        LinearLayout.LayoutParams pplp = new LinearLayout.LayoutParams(dp(68), dp(68)); pplp.leftMargin = dp(14); pplp.rightMargin = dp(14);
        transport.addView(pPlay, pplp);
        pNext = iconBtn(R.drawable.ic_next, 52, Color.WHITE, 0x22FFFFFF);
        pNext.setOnClickListener(v -> sendSimple("/api/next"));
        transport.addView(pNext);
        col.addView(transport, new LinearLayout.LayoutParams(-1, -2));
        pModeLabel = tv("列表循环", 12, 0x99FFFFFF, false);
        pModeLabel.setGravity(Gravity.CENTER);
        pModeLabel.setOnClickListener(v -> cycleMode());
        LinearLayout.LayoutParams pmlp = new LinearLayout.LayoutParams(-1, -2); pmlp.topMargin = dp(2);
        col.addView(pModeLabel, pmlp);

        LinearLayout vol = new LinearLayout(this); vol.setOrientation(LinearLayout.HORIZONTAL); vol.setGravity(Gravity.CENTER_VERTICAL);
        pMute = iconBtn(R.drawable.ic_volume, 38, Color.WHITE, 0);
        pMute.setOnClickListener(v -> toggleMute());
        vol.addView(pMute);
        pVolume = new SeekBar(this); pVolume.setMax(100);
        pVolume.setProgressTintList(android.content.res.ColorStateList.valueOf(0xCCFFFFFF));
        pVolume.setThumbTintList(android.content.res.ColorStateList.valueOf(Color.WHITE));
        vol.addView(pVolume, new LinearLayout.LayoutParams(0, dp(38), 1));
        pVolumeLabel = tv("50", 12, 0xAAFFFFFF, false);
        pVolumeLabel.setGravity(Gravity.CENTER); pVolumeLabel.setLayoutParams(new LinearLayout.LayoutParams(dp(32), -2));
        vol.addView(pVolumeLabel);
        pVolume.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar s, int p, boolean fromUser) {
                if (fromUser) { volumeDragging = true; state.volume = p; pVolumeLabel.setText(String.valueOf(p)); }
            }
            public void onStartTrackingTouch(SeekBar s) { volumeDragging = true; }
            public void onStopTrackingTouch(SeekBar s) { volumeDragging = false; sendVolume(s.getProgress()); }
        });
        col.addView(vol, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout dock = new LinearLayout(this); dock.setOrientation(LinearLayout.HORIZONTAL); dock.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(-1, dp(46)); dlp.topMargin = dp(6);
        col.addView(dock, dlp);
        dockLyrics = iconBtn(R.drawable.ic_lyrics, 44, 0xCCFFFFFF, 0x22FFFFFF);
        dockLyrics.setLayoutParams(new LinearLayout.LayoutParams(0, dp(44), 1)); dockLyrics.setOnClickListener(v -> switchPage(1));
        dock.addView(dockLyrics);
        dockCover = iconBtn(R.drawable.ic_airplay, 44, 0xCCFFFFFF, 0x22FFFFFF);
        LinearLayout.LayoutParams dc = new LinearLayout.LayoutParams(0, dp(44), 1); dc.leftMargin = dp(8); dc.rightMargin = dp(8);
        dockCover.setLayoutParams(dc); dockCover.setOnClickListener(v -> switchPage(0));
        dock.addView(dockCover);
        dockQueue = iconBtn(R.drawable.ic_queue, 44, 0xCCFFFFFF, 0x22FFFFFF);
        dockQueue.setLayoutParams(new LinearLayout.LayoutParams(0, dp(44), 1)); dockQueue.setOnClickListener(v -> switchPage(2));
        dock.addView(dockQueue);
        return overlay;
    }

    void buildPlayerPage() {
        ScrollView sv = new ScrollView(this); sv.setFillViewport(true); sv.setVerticalScrollBarEnabled(false);
        LinearLayout col = new LinearLayout(this); col.setOrientation(LinearLayout.VERTICAL); col.setGravity(Gravity.CENTER_HORIZONTAL);
        col.setPadding(0, dp(10), 0, dp(8));
        sv.addView(col, new ScrollView.LayoutParams(-1, -2));
        pCover = new CoverView(this);
        col.addView(pCover, new LinearLayout.LayoutParams(dp(280), dp(280)));
        pTitle = tv("等待音乐播放…", 22, Color.WHITE, true);
        pTitle.setGravity(Gravity.CENTER); pTitle.setMaxLines(2); pTitle.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(-1, -2); tlp.topMargin = dp(18); tlp.leftMargin = dp(10); tlp.rightMargin = dp(10);
        col.addView(pTitle, tlp);
        pArtist = tv("尚未连接", 15, COLOR_PINK, false);
        pArtist.setGravity(Gravity.CENTER);
        col.addView(pArtist, new LinearLayout.LayoutParams(-1, -2));
        LinearLayout row = new LinearLayout(this); row.setOrientation(LinearLayout.HORIZONTAL); row.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2); rlp.topMargin = dp(10);
        col.addView(row, rlp);
        pLike = iconBtn(R.drawable.ic_star_outline, 44, 0xCCFFFFFF, 0x22FFFFFF);
        pLike.setOnClickListener(v -> toggleLike());
        row.addView(pLike);
        TextView hint = tv("歌词 · 队列", 12, 0x88FFFFFF, false);
        hint.setPadding(dp(14), 0, dp(14), 0);
        row.addView(hint);
        pPlayerPage.addView(sv, new FrameLayout.LayoutParams(-1, -1));
    }

    void buildLyricsPage() {
        LinearLayout col = new LinearLayout(this); col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(0, dp(8), 0, 0);
        LinearLayout mini = miniCard(true);
        col.addView(mini);
        lyricScroll = new ScrollView(this); lyricScroll.setVerticalScrollBarEnabled(false);
        lyricScroll.setFillViewport(true);
        lyricLines = new LinearLayout(this); lyricLines.setOrientation(LinearLayout.VERTICAL);
        lyricLines.setPadding(dp(8), dp(20), dp(8), dp(35));
        lyricScroll.addView(lyricLines, new ScrollView.LayoutParams(-1, -2));
        lyricEmpty = tv("暂无歌词", 16, 0x99FFFFFF, false); lyricEmpty.setGravity(Gravity.CENTER);
        col.addView(lyricEmpty, new LinearLayout.LayoutParams(-1, 0, 1));
        col.addView(lyricScroll, new LinearLayout.LayoutParams(-1, 0, 1));
        pLyricsPage.addView(col, new FrameLayout.LayoutParams(-1, -1));
    }

    void buildQueuePage() {
        LinearLayout col = new LinearLayout(this); col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(0, dp(8), 0, 0);
        col.addView(miniCard(false));
        modeRow = new LinearLayout(this); modeRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(-1, dp(42)); mlp.topMargin = dp(12);
        col.addView(modeRow, mlp);
        addModePill("shuffle", "随机");
        addModePill("order", "顺序");
        addModePill("list", "列表");
        addModePill("single", "单曲");
        LinearLayout head = new LinearLayout(this); head.setOrientation(LinearLayout.HORIZONTAL); head.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(-1, -2); hlp.topMargin = dp(14);
        col.addView(head, hlp);
        queueTitle = tv("继续播放", 18, Color.WHITE, true);
        head.addView(queueTitle, new LinearLayout.LayoutParams(0, -2, 1));
        queueCount = tv("0 首", 12, 0x99FFFFFF, false);
        head.addView(queueCount);
        queueScroll = new ScrollView(this); queueScroll.setVerticalScrollBarEnabled(false);
        queueList = new LinearLayout(this); queueList.setOrientation(LinearLayout.VERTICAL);
        queueEmpty = tv("暂无队列，播放一首歌后显示", 14, 0x99FFFFFF, false);
        queueEmpty.setGravity(Gravity.CENTER);
        queueScroll.addView(queueList, new ScrollView.LayoutParams(-1, -2));
        col.addView(queueScroll, new LinearLayout.LayoutParams(-1, 0, 1));
        pQueuePage.addView(col, new FrameLayout.LayoutParams(-1, -1));
    }

    int modeIcon(String m) {
        if ("shuffle".equals(m)) return R.drawable.ic_shuffle;
        if ("single".equals(m)) return R.drawable.ic_repeat_one;
        if ("order".equals(m)) return R.drawable.ic_order;
        return R.drawable.ic_repeat;
    }

    void addModePill(String value, String label) {
        ImageButton b = iconBtn(modeIcon(value), 42, 0xCCFFFFFF, 0x22FFFFFF);
        b.setContentDescription(label);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(42), 1);
        if (modeRow.getChildCount() > 0) lp.leftMargin = dp(7);
        b.setLayoutParams(lp);
        b.setTag(value);
        b.setOnClickListener(v -> setMode(value));
        modeRow.addView(b);
    }

    LinearLayout miniCard(boolean lyrics) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL); card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(dp(8), dp(8), dp(8), dp(8));
        card.setBackground(pill(0x55000000, 0x33FFFFFF));
        CoverView cv = new CoverView(this);
        card.addView(cv, new LinearLayout.LayoutParams(dp(44), dp(44)));
        LinearLayout text = new LinearLayout(this); text.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, -2, 1); tlp.leftMargin = dp(10);
        card.addView(text, tlp);
        TextView title = tv("等待音乐播放…", 14, Color.WHITE, true);
        title.setSingleLine(true); title.setEllipsize(TextUtils.TruncateAt.END);
        TextView artist = tv("尚未连接", 11, COLOR_MUTED, false);
        artist.setSingleLine(true); artist.setEllipsize(TextUtils.TruncateAt.END);
        text.addView(title); text.addView(artist);
        TextView like = textBtn("☆", 19, 0x22FFFFFF, 0xCCFFFFFF);
        like.setLayoutParams(new LinearLayout.LayoutParams(dp(40), dp(40)));
        card.addView(like);
        TextView more = textBtn("…", 18, 0x22FFFFFF, 0xCCFFFFFF);
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(dp(40), dp(40)); mlp.leftMargin = dp(6);
        card.addView(more, mlp);
        if (lyrics) { lMiniCover = cv; lMiniTitle = title; lMiniArtist = artist; lMiniLike = like; }
        else { qMiniCover = cv; qMiniTitle = title; qMiniArtist = artist; qMiniLike = like; }
        like.setOnClickListener(v -> toggleLike());
        return card;
    }

    void showPage(int index) {
        homePage.setVisibility(index == 0 ? View.VISIBLE : View.GONE);
        searchPage.setVisibility(index == 1 ? View.VISIBLE : View.GONE);
        libraryPage.setVisibility(index == 2 ? View.VISIBLE : View.GONE);
        for (int i = 0; i < bottomNav.getChildCount(); i++) {
            TextView t = (TextView) bottomNav.getChildAt(i);
            t.setTextColor(i == index ? COLOR_PINK : 0xCCFFFFFF);
        }
        if (index == 1) searchInput.requestFocus();
    }

    void openPlayer() {
        playerOverlay.setVisibility(View.VISIBLE);
        switchPage(0);
        render();
    }
    void closePlayer() { playerOverlay.setVisibility(View.GONE); }

    void switchPage(int index) {
        pPlayerPage.setVisibility(index == 0 ? View.VISIBLE : View.GONE);
        pLyricsPage.setVisibility(index == 1 ? View.VISIBLE : View.GONE);
        pQueuePage.setVisibility(index == 2 ? View.VISIBLE : View.GONE);
        dockCover.setColorFilter(index == 0 ? COLOR_PINK : 0xCCFFFFFF);
        dockLyrics.setColorFilter(index == 1 ? COLOR_PINK : 0xCCFFFFFF);
        dockQueue.setColorFilter(index == 2 ? COLOR_PINK : 0xCCFFFFFF);
        if (index == 1) updateLyrics();
        if (index == 2) rebuildQueue();
    }

    // ====================== Network / state ======================

    static class Api {
        final String base, token, session;
        Api(String base, String token) { this(base, token, ""); }
        Api(String base, String token, String session) {
            this.base = base.endsWith("/") ? base.substring(0, base.length() - 1) : base;
            this.token = token == null ? "" : token;
            this.session = session == null ? "" : session;
        }
        String bridgeBase() {
            try {
                URL u = new URL(base);
                return u.getProtocol() + "://" + u.getHost() + ":8001";
            } catch (Exception e) { return null; }
        }
        String request(String path, String method, JSONObject body, long timeout, String override) throws IOException {
            String root = override == null ? base : override;
            HttpURLConnection c = (HttpURLConnection) new URL(root + path).openConnection();
            c.setConnectTimeout(6000); c.setReadTimeout((int) timeout);
            c.setRequestMethod(method);
            if (!token.isEmpty()) c.setRequestProperty("X-Auth-Token", token);
            if (!session.isEmpty()) c.setRequestProperty("Authorization", "Bearer " + session);
            c.setRequestProperty("Accept", "application/json");
            if (body != null || "POST".equals(method)) {
                c.setDoOutput(true);
                c.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                byte[] out = (body == null ? "{}" : body.toString()).getBytes(StandardCharsets.UTF_8);
                try (OutputStream os = c.getOutputStream()) { os.write(out); }
            }
            int code = c.getResponseCode();
            InputStream is = code >= 200 && code < 300 ? c.getInputStream() : c.getErrorStream();
            String text = readAll(is);
            if (code < 200 || code >= 300) throw new IOException("HTTP " + code + (text.isEmpty() ? "" : ": " + text));
            return text;
        }
        String post(String path, JSONObject body) throws IOException { return request(path, "POST", body, 15000, null); }
        void send(String path, JSONObject body) throws IOException { post(path, body == null ? new JSONObject() : body); }
        JSONArray devices() throws Exception {
            JSONObject o = new JSONObject(request("/api/devices", "GET", null, 10000, null));
            if (!o.optBoolean("ok", false)) throw new IOException(o.optString("error", "设备列表失败"));
            return o.optJSONArray("devices");
        }
        /// 设置页要顺带拿 GitHub 账号名，所以保留整个响应
        JSONObject devicesRaw() throws Exception {
            return new JSONObject(request("/api/devices", "GET", null, 10000, null));
        }
        State state(int rev) throws Exception {
            String raw = request("/api/state?rev=" + rev, "GET", null, 8000, null);
            return parseState(new JSONObject(raw));
        }
        List<SearchItem> search(String q) throws Exception {
            String raw = request("/api/search?q=" + Uri.encode(q), "GET", null, 20000, null);
            JSONObject o = new JSONObject(raw);
            if (!o.optBoolean("ok", false)) throw new IOException(o.optString("error", "搜索失败"));
            List<SearchItem> list = new ArrayList<>();
            JSONArray a = o.optJSONArray("items");
            if (a != null) for (int i = 0; i < a.length(); i++) {
                JSONObject x = a.optJSONObject(i); if (x == null) continue;
                SearchItem s = new SearchItem();
                s.i = x.optInt("i", 0); s.id = x.optString("id", ""); s.title = x.optString("title", "");
                s.artist = x.optString("artist", ""); s.dur = x.optString("dur", ""); s.vip = x.optBoolean("vip", false);
                s.cover = x.optString("cover", ""); list.add(s);
            }
            return list;
        }
        static JSONObject json(Object... kv) {
            try {
                JSONObject b = new JSONObject();
                for (int i = 0; i + 1 < kv.length; i += 2) b.put((String) kv[i], kv[i + 1]);
                return b;
            } catch (JSONException e) { throw new RuntimeException(e); }
        }
        void playIndex(int index) throws IOException { post("/api/play", json("i", index)); }
        void playTrack(String key, int index, String title, String artist) throws IOException {
            JSONObject b = json("key", key, "i", index, "title", title, "artist", artist);
            String bridge = bridgeBase();
            if (bridge != null) { try { postTo(bridge, "/api/play", b); return; } catch (Exception ignored) {} }
            post("/api/play", b);
        }
        void postTo(String root, String path, JSONObject body) throws IOException { request(path, "POST", body, 15000, root); }
        void playPlaylist(String key) throws IOException { post("/api/playlist", json("key", key)); }
        void setMode(String mode) throws IOException { post("/api/mode", json("mode", mode)); }
        void like() throws IOException { post("/api/like", new JSONObject()); }
        void seek(double sec) throws IOException { post("/api/seek", json("sec", sec)); }
        void volume(int vol) throws IOException { post("/api/volume", json("vol", vol)); }
        void mute() throws IOException { post("/api/mute", new JSONObject()); }
        void simple(String path) throws IOException { post(path, new JSONObject()); }
        List<TrackItem> tracks(String key) throws Exception {
            String raw = request("/api/playlist/tracks?key=" + Uri.encode(key) + "&full=1", "GET", null, 55000, null);
            JSONObject o = new JSONObject(raw);
            if (!o.optBoolean("ok", false)) throw new IOException(o.optString("error", "读取歌单失败"));
            List<TrackItem> list = new ArrayList<>();
            JSONArray a = o.optJSONArray("items");
            if (a != null) for (int i = 0; i < a.length(); i++) {
                JSONObject x = a.optJSONObject(i); if (x == null) continue;
                TrackItem t = new TrackItem();
                t.i = x.optInt("i", 0); t.title = x.optString("title", ""); t.artist = x.optString("artist", "");
                t.dur = x.optString("dur", ""); t.cover = x.optString("cover", ""); list.add(t);
            }
            return list;
        }
        static String readAll(InputStream is) throws IOException {
            if (is == null) return "";
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] b = new byte[8192]; int n;
            while ((n = is.read(b)) > 0) bos.write(b, 0, n);
            return bos.toString("UTF-8");
        }
        static State parseState(JSONObject o) {
            State s = new State();
            s.song = o.optString("song", ""); s.artist = o.optString("artist", "");
            s.current = o.optDouble("current", 0); s.total = o.optDouble("total", 0);
            s.playing = o.optBoolean("playing", false); s.connected = o.optBoolean("connected", false);
            s.loading = o.optBoolean("loading", false); s.volume = o.optDouble("volume", 50);
            s.muted = o.optBoolean("muted", false); s.liked = o.optBoolean("liked", false);
            s.cover = o.optString("cover", ""); s.mode = o.optString("mode", "list");
            s.lyricsRev = o.optInt("lyrics_rev", -1);
            JSONArray a = o.optJSONArray("lyrics");
            if (a != null) {
                s.hasLyrics = true;
                for (int i = 0; i < a.length(); i++) {
                    JSONArray line = a.optJSONArray(i); if (line == null || line.length() < 2) continue;
                    Lyric l = new Lyric();
                    double raw = line.optDouble(0, 0);
                    l.time = raw > 1000 ? raw / 1000.0 : raw;
                    l.text = line.optString(1, ""); s.lyrics.add(l);
                }
            }
            return s;
        }
    }

    void startPolling() {
        if (polling) return;
        polling = true;
        ui.postDelayed(pollLoop, 50);
    }
    int deviceRefreshTicks = 0;
    final Runnable pollLoop = new Runnable() {
        @Override public void run() {
            if (!polling || destroyed) return;
            fetchState();
            deviceRefreshTicks++;
            if (deviceRefreshTicks >= 40) { deviceRefreshTicks = 0; loadDevicesAsync(); }
            long ms = prefs != null && prefs.getString("base", "").contains("loca.lt") ? 1000 : 250;
            ui.postDelayed(this, ms);
        }
    };
    void fetchState() {
        if (api == null || stateBusy) return;
        stateBusy = true;
        final int rev = lastRev;
        pool.execute(() -> {
            try {
                State ns = api.state(rev);
                ui.post(() -> mergeState(ns));
            } catch (Exception e) {
                ui.post(() -> {
                    if (!state.connected) return;
                    state.connected = false;
                    render();
                });
            } finally { stateBusy = false; }
        });
    }
    void mergeState(State ns) {
        State old = state;
        state = ns;
        stateAt = System.currentTimeMillis();
        if (!ns.hasLyrics) state.lyrics = old.lyrics;
        if (ns.lyricsRev >= 0) lastRev = ns.lyricsRev;
        if (modeDesired == null && !modeBusy) mode = normalizeMode(ns.mode);
        state.connected = true;
        if (ns.song.isEmpty() && old.song != null) { /* keep empty as server */ }
        render();
    }

    final Runnable tick = new Runnable() {
        @Override public void run() {
            if (!destroyed) {
                renderTimes();
                if (playerOverlay.getVisibility() == View.VISIBLE && pLyricsPage.getVisibility() == View.VISIBLE) updateLyricHighlight(false);
                ui.postDelayed(this, 200);
            }
        }
    };

    double nowSeconds() {
        double cur = state.current;
        if (state.playing) cur += (System.currentTimeMillis() - stateAt) / 1000.0;
        if (state.total > 0) cur = Math.min(cur, state.total);
        return Math.max(0, cur);
    }

    // ====================== 系统媒体控制 ======================

    void initMediaSession() {
        notificationManager = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel ch = new NotificationChannel("xcm_playback", "播放控制", NotificationManager.IMPORTANCE_LOW);
            ch.setShowBadge(false);
            ch.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            notificationManager.createNotificationChannel(ch);
        }
        mediaSession = new MediaSession(this, "XiaoLongMusic");
        mediaSession.setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS | MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS);
        mediaSession.setPlaybackToLocal(new android.media.AudioAttributes.Builder()
                .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC).build());
        mediaSession.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() {
                if (state.playing || api == null) return;
                togglePlay();
            }
            @Override public void onPause() {
                if (!state.playing || api == null) return;
                togglePlay();
            }
            @Override public void onSkipToNext() { if (api != null) sendSimple("/api/next"); }
            @Override public void onSkipToPrevious() { if (api != null) sendSimple("/api/prev"); }
            @Override public void onSeekTo(long pos) { sendSeek(pos / 1000.0); }
        });
        mediaSession.setActive(true);
    }

    static void mediaAction(String action) {
        final MainActivity host = mediaHost;
        if (host == null) return;
        host.ui.post(() -> {
            if ("toggle".equals(action)) host.togglePlay();
            else if ("next".equals(action)) host.sendSimple("/api/next");
            else if ("prev".equals(action)) host.sendSimple("/api/prev");
        });
    }

    void updateMediaSession() {
        if (mediaSession == null) return;
        String cover = highRes(state.cover);
        if (!cover.equals(mediaCover)) {
            mediaCover = cover; mediaArt = null; mediaKey = "";
            if (!cover.isEmpty()) {
                ImageCache.load(cover, bmp -> {
                    if (bmp != null) { mediaArt = bmp; mediaKey = ""; updateMediaSession(); }
                });
            }
        }
        String key = state.song + "|" + state.artist + "|" + state.playing + "|" + state.liked + "|" + state.cover;
        long now = System.currentTimeMillis();
        if (!key.equals(mediaKey) || now - mediaPushAt > 900) {
            mediaKey = key; mediaPushAt = now;
            MediaMetadata.Builder mb = new MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, state.song.isEmpty() ? "潇潇乐" : state.song)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, state.artist)
                    .putLong(MediaMetadata.METADATA_KEY_DURATION, (long) (Math.max(0, state.total) * 1000));
            if (mediaArt != null) {
                mb.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, mediaArt);
                mb.putBitmap(MediaMetadata.METADATA_KEY_ART, mediaArt);
            }
            mediaSession.setMetadata(mb.build());
            long actions = PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                    | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS | PlaybackState.ACTION_SEEK_TO;
            mediaSession.setPlaybackState(new PlaybackState.Builder()
                    .setActions(actions)
                    .setState(state.playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                            (long) (nowSeconds() * 1000), 1f)
                    .build());
            postMediaNotification();
        }
    }

    void postMediaNotification() {
        if (notificationManager == null || mediaSession == null) return;
        Intent intent = new Intent(this, MainActivity.class);
        intent.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int piFlags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        PendingIntent content = PendingIntent.getActivity(this, 0, intent, piFlags);
        PendingIntent prev = PendingIntent.getBroadcast(this, 1, new Intent(this, MediaActionReceiver.class).setAction("com.wmm.ncremote.MEDIA_PREV"), piFlags);
        PendingIntent toggle = PendingIntent.getBroadcast(this, 2, new Intent(this, MediaActionReceiver.class).setAction("com.wmm.ncremote.MEDIA_TOGGLE"), piFlags);
        PendingIntent next = PendingIntent.getBroadcast(this, 3, new Intent(this, MediaActionReceiver.class).setAction("com.wmm.ncremote.MEDIA_NEXT"), piFlags);
        Notification.Action aPrev = new Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_prev), "上一首", prev).build();
        Notification.Action aToggle = new Notification.Action.Builder(Icon.createWithResource(this, state.playing ? R.drawable.ic_pause : R.drawable.ic_play), state.playing ? "暂停" : "播放", toggle).build();
        Notification.Action aNext = new Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_next), "下一首", next).build();
        Notification n = new Notification.Builder(this, "xcm_playback")
                .setSmallIcon(R.drawable.ic_lyrics)
                .setContentTitle(state.song.isEmpty() ? "未在播放" : state.song)
                .setContentText(state.artist.isEmpty() ? "潇潇乐" : state.artist)
                .setContentIntent(content)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setCategory(Notification.CATEGORY_TRANSPORT)
                .setShowWhen(false)
                .setOnlyAlertOnce(true)
                .setOngoing(true)
                .setProgress((int) Math.max(1, state.total), (int) Math.max(0, Math.min(state.total, state.current)), false)
                .addAction(aPrev).addAction(aToggle).addAction(aNext)
                .setStyle(new Notification.MediaStyle()
                        .setMediaSession(mediaSession.getSessionToken())
                        .setShowActionsInCompactView(0, 1, 2))
                .build();
        notificationManager.notify(7001, n);
    }

    void render() {
        if (destroyed) return;
        String cover = highRes(state.cover);
        homeCover.setCover(cover); pCover.setCover(cover); playerBg.setCover(cover);
        if (mainBg != null) mainBg.setCover(cover);
        if (miniCover != null) {
            miniCover.setCover(cover);
            miniTitle.setText(state.song.isEmpty() ? "未在播放" : state.song);
            miniArtist.setText(state.artist.isEmpty() ? "未连接" : state.artist);
            miniPlay.setImageResource(state.playing ? R.drawable.ic_pause : R.drawable.ic_play);
        }
        String title = state.song.isEmpty() ? "等待音乐播放…" : state.song;
        String artist = state.artist.isEmpty() ? "尚未连接" : state.artist;
        homeTitle.setText(title); homeArtist.setText(artist);
        pTitle.setText(title); pArtist.setText(artist);
        if (pMiniTitle != null) { pMiniTitle.setText(title); pMiniArtist.setText(artist); }
        if (lMiniTitle != null) { lMiniTitle.setText(title); lMiniArtist.setText(artist); lMiniCover.setCover(cover); }
        if (qMiniTitle != null) { qMiniTitle.setText(title); qMiniArtist.setText(artist); qMiniCover.setCover(cover); }
        if (pTitle != null) { /* pTitle is player cover page */ }
        homeLike.setImageResource(state.liked ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
        pLike.setImageResource(state.liked ? R.drawable.ic_star_filled : R.drawable.ic_star_outline);
        if (lMiniLike != null) lMiniLike.setText(state.liked ? "★" : "☆");
        if (qMiniLike != null) qMiniLike.setText(state.liked ? "★" : "☆");
        int playIcon = state.playing ? R.drawable.ic_pause : R.drawable.ic_play;
        homePlay.setImageResource(playIcon); pPlay.setImageResource(playIcon);
        homeMute.setImageResource(state.muted ? R.drawable.ic_volume_off : R.drawable.ic_volume);
        pMute.setImageResource(state.muted ? R.drawable.ic_volume_off : R.drawable.ic_volume);
        String m = modeLabel(modeDesired != null ? modeDesired : mode);
        homeModeBtn.setImageResource(modeIcon(modeDesired != null ? modeDesired : mode));
        homeModeBtn.setColorFilter(COLOR_PINK);
        homeModeLabel.setText(m); pModeLabel.setText(m);
        updateModePills();
        if (!volumeDragging) {
            homeVolume.setProgress((int) Math.round(state.volume));
            pVolume.setProgress((int) Math.round(state.volume));
            pVolumeLabel.setText(String.valueOf(Math.round(state.volume)));
        }
        homeStatus.setText(!state.connected ? "连不上电脑端（请检查服务地址/口令）" : (state.loading ? "正在读取歌词…" : (state.playing ? "正在播放" : "已连接 · 暂停中")));
        renderTimes();
        if (playerOverlay.getVisibility() == View.VISIBLE && pLyricsPage.getVisibility() == View.VISIBLE) updateLyrics();
        if (playerOverlay.getVisibility() == View.VISIBLE && pQueuePage.getVisibility() == View.VISIBLE) rebuildQueue();
        updateMediaSession();
    }

    void renderTimes() {
        double cur = nowSeconds();
        double total = Math.max(0, state.total);
        int prog = total > 0 ? (int) Math.round(Math.min(1, cur / total) * 1000) : 0;
        if (!seekingHome) homeSeek.setProgress(prog);
        if (!seekingPlayer) pSeek.setProgress(prog);
        String c = fmt(cur), r = "-" + fmt(Math.max(0, total - cur));
        homeTime.setText(c); homeRemain.setText(r);
        pTime.setText(c); pRemain.setText(r);
    }
    static String fmt(double s) {
        if (s < 0 || Double.isNaN(s)) s = 0;
        int sec = (int) Math.floor(s);
        return String.format(Locale.US, "%d:%02d", sec / 60, sec % 60);
    }

    // ====================== actions ======================

    void sendSimple(String path) {
        if (api == null) { showSettings(); return; }
        pool.execute(() -> {
            try { api.simple(path); fetchState(); }
            catch (Exception e) { ui.post(() -> toast("操作失败: " + e.getMessage())); }
        });
    }
    void togglePlay() {
        if (api == null) { showSettings(); return; }
        boolean old = state.playing;
        state.playing = !old; stateAt = System.currentTimeMillis(); render();
        pool.execute(() -> {
            try { api.simple("/api/playpause"); }
            catch (Exception e) { ui.post(() -> { state.playing = old; render(); toast("播放/暂停失败: " + e.getMessage()); }); }
        });
    }
    void sendSeek(double sec) {
        if (api == null) return;
        state.current = Math.max(0, sec); stateAt = System.currentTimeMillis(); renderTimes();
        pool.execute(() -> { try { api.seek(sec); } catch (Exception e) { ui.post(() -> toast("拖动失败: " + e.getMessage())); } });
    }
    void sendVolume(int vol) {
        state.volume = vol; volumeHoldUntil = System.currentTimeMillis() + 4000;
        if (api == null) return;
        pool.execute(() -> { try { api.volume(vol); } catch (Exception e) { ui.post(() -> toast("音量失败: " + e.getMessage())); } });
    }
    void toggleMute() {
        if (api == null) { showSettings(); return; }
        boolean old = state.muted; state.muted = !old; render();
        pool.execute(() -> {
            try { api.mute(); }
            catch (Exception e) { ui.post(() -> { state.muted = old; render(); toast("静音失败: " + e.getMessage()); }); }
        });
    }
    void toggleLike() {
        if (api == null) { showSettings(); return; }
        boolean old = state.liked; state.liked = !old; render();
        pool.execute(() -> {
            try { api.like(); }
            catch (Exception e) { ui.post(() -> { state.liked = old; render(); toast("喜欢失败: " + e.getMessage()); }); }
        });
    }

    static String normalizeMode(String raw) {
        if (raw == null) return "list";
        String s = raw.toLowerCase(Locale.ROOT);
        if (s.contains("single") || s.contains("单曲") || s.contains("one")) return "single";
        if (s.contains("shuffle") || s.contains("random") || s.contains("随机")) return "shuffle";
        if (s.contains("order") || s.contains("sequence") || s.contains("顺序")) return "order";
        return "list";
    }
    static String nextMode(String m) {
        switch (normalizeMode(m)) {
            case "list": return "single";
            case "single": return "shuffle";
            case "shuffle": return "order";
            default: return "list";
        }
    }
    static String modeLabel(String m) {
        switch (normalizeMode(m)) {
            case "single": return "单曲循环";
            case "shuffle": return "随机播放";
            case "order": return "顺序播放";
            default: return "列表循环";
        }
    }
    void setMode(String target) {
        modeDesired = normalizeMode(target); mode = modeDesired; render(); flushMode();
    }
    void cycleMode() { setMode(nextMode(modeDesired != null ? modeDesired : mode)); }
    void flushMode() {
        if (api == null) { showSettings(); return; }
        if (modeBusy || modeDesired == null) return;
        final String target = modeDesired;
        modeBusy = true; mode = target; render();
        pool.execute(() -> {
            try {
                api.setMode(target);
                ui.post(() -> {
                    modeBusy = false;
                    if (modeDesired == null || target.equals(modeDesired)) { modeDesired = null; mode = target; }
                    render(); flushMode();
                });
            } catch (Exception e) {
                ui.post(() -> {
                    modeBusy = false;
                    if (target.equals(modeDesired)) modeDesired = null;
                    render(); fetchState();
                    toast("切换模式失败: " + e.getMessage());
                });
            }
        });
    }
    void updateModePills() {
        if (modeRow == null) return;
        String current = modeDesired != null ? modeDesired : mode;
        for (int i = 0; i < modeRow.getChildCount(); i++) {
            ImageButton b = (ImageButton) modeRow.getChildAt(i);
            String v = String.valueOf(b.getTag());
            boolean on = v.equals(current);
            b.setBackground(pill(on ? COLOR_PINK : 0x22FFFFFF, on ? 0 : 0x44FFFFFF));
            b.setColorFilter(on ? Color.WHITE : 0xCCFFFFFF);
        }
    }

    void doSearch() {
        if (api == null) { showSettings(); return; }
        String q = searchInput.getText().toString().trim();
        if (q.isEmpty()) return;
        hideKeyboard();
        searchEmpty.setText("正在搜索…"); searchEmpty.setVisibility(View.VISIBLE);
        pool.execute(() -> {
            try {
                List<SearchItem> list = api.search(q);
                ui.post(() -> {
                    searchItems = list; searchAdapter.notifyDataSetChanged();
                    searchEmpty.setText(list.isEmpty() ? "没有找到歌曲" : ""); searchEmpty.setVisibility(list.isEmpty() ? View.VISIBLE : View.GONE);
                });
            } catch (Exception e) {
                ui.post(() -> { searchEmpty.setText("搜索失败: " + e.getMessage()); searchEmpty.setVisibility(View.VISIBLE); });
            }
        });
    }
    void loadTracks(String key) {
        if (api == null) { showSettings(); return; }
        libraryStatus.setText("正在读取歌单…"); tracksKey = key;
        pool.execute(() -> {
            try {
                List<TrackItem> list = api.tracks(key);
                ui.post(() -> {
                    tracks = list; trackAdapter.notifyDataSetChanged();
                    libraryStatus.setText((key.equals("liked") ? "我喜欢的音乐 · " : "每日推荐 · ") + list.size() + " 首");
                });
            } catch (Exception e) {
                ui.post(() -> libraryStatus.setText("读取失败: " + e.getMessage()));
            }
        });
    }

    void updateLyrics() {
        if (lyricLines == null) return;
        List<Lyric> ls = state.lyrics;
        if (state.lyricsRev != builtLyricsRev) {
            builtLyricsRev = state.lyricsRev; lyricLines.removeAllViews(); activeLyric = -1;
        }
        if (ls == null || ls.isEmpty()) {
            lyricEmpty.setVisibility(View.VISIBLE); lyricScroll.setVisibility(View.GONE); return;
        }
        lyricEmpty.setVisibility(View.GONE); lyricScroll.setVisibility(View.VISIBLE);
        if (lyricLines.getChildCount() != ls.size()) {
            lyricLines.removeAllViews();
            for (Lyric l : ls) {
                TextView t = tv(l.text, 16, 0x99FFFFFF, false);
                t.setGravity(Gravity.CENTER); t.setPadding(dp(6), dp(7), dp(6), dp(7));
                lyricLines.addView(t, new LinearLayout.LayoutParams(-1, -2));
            }
            activeLyric = -1;
        }
        updateLyricHighlight(true);
    }
    void updateLyricHighlight(boolean forceScroll) {
        List<Lyric> ls = state.lyrics;
        if (ls == null || ls.isEmpty() || lyricLines.getChildCount() != ls.size()) return;
        double cur = nowSeconds();
        int idx = 0;
        for (int i = 0; i < ls.size(); i++) if (ls.get(i).time <= cur) idx = i; else break;
        if (idx == activeLyric && !forceScroll) return;
        activeLyric = idx;
        for (int i = 0; i < lyricLines.getChildCount(); i++) {
            TextView t = (TextView) lyricLines.getChildAt(i);
            boolean on = i == idx;
            t.setTextSize(on ? 21 : 16); t.setTextColor(on ? Color.WHITE : 0x99FFFFFF);
            t.setTypeface(on ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
        }
        View v = lyricLines.getChildAt(idx);
        if (v != null) lyricScroll.post(() -> {
            int y = v.getTop() - lyricScroll.getHeight() / 2 + v.getHeight() / 2;
            lyricScroll.smoothScrollTo(0, Math.max(0, y));
        });
    }

    void rebuildQueue() {
        if (queueList == null) return;
        String key = tracksKey + "|" + tracks.size() + "|" + state.song + "|" + state.artist;
        if (key.equals(builtQueueKey)) return;
        builtQueueKey = key; queueList.removeAllViews();
        List<TrackItem> items = tracks;
        if (items.isEmpty() && !state.song.isEmpty()) {
            TrackItem it = new TrackItem(); it.i = -1; it.title = state.song; it.artist = state.artist; it.cover = state.cover;
            items = Collections.singletonList(it);
        }
        queueCount.setText(items.size() + " 首");
        if (items.isEmpty()) {
            TextView e = tv("暂无队列，播放一首歌后显示", 14, 0x99FFFFFF, false);
            e.setGravity(Gravity.CENTER); e.setPadding(0, dp(40), 0, 0);
            queueList.addView(e);
            return;
        }
        for (TrackItem it : items) {
            LinearLayout row = new LinearLayout(this); row.setOrientation(LinearLayout.HORIZONTAL); row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(dp(4), dp(7), dp(4), dp(7));
            CoverView cv = new CoverView(this); cv.setCover(highRes(it.cover));
            row.addView(cv, new LinearLayout.LayoutParams(dp(46), dp(46)));
            LinearLayout txt = new LinearLayout(this); txt.setOrientation(LinearLayout.VERTICAL);
            LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, -2, 1); tlp.leftMargin = dp(10);
            row.addView(txt, tlp);
            boolean current = !state.song.isEmpty() && it.title.equals(state.song) && (it.artist.equals(state.artist) || it.artist.isEmpty());
            TextView title = tv((current ? "正在播放 · " : "") + (it.title.isEmpty() ? "未知歌曲" : it.title), 14, current ? COLOR_PINK : Color.WHITE, current);
            title.setSingleLine(true); title.setEllipsize(TextUtils.TruncateAt.END);
            TextView artist = tv(it.artist.isEmpty() ? "未知歌手" : it.artist, 11, 0x88FFFFFF, false);
            artist.setSingleLine(true); artist.setEllipsize(TextUtils.TruncateAt.END);
            txt.addView(title); txt.addView(artist);
            if (it.i >= 0 && !tracksKey.isEmpty()) {
                row.setOnClickListener(v -> pool.execute(() -> {
                    try { api.playTrack(tracksKey, it.i, it.title, it.artist); ui.post(MainActivity.this::openPlayer); }
                    catch (Exception e) { ui.post(() -> toast("播放失败: " + e.getMessage())); }
                }));
            }
            queueList.addView(row, new LinearLayout.LayoutParams(-1, -2));
        }
    }

    static String highRes(String u) {
        if (u == null || u.isEmpty()) return "";
        return u.replaceAll("thumbnail=\\d+y\\d+", "thumbnail=1024y1024").replace("type=webp", "type=jpg");
    }

    void hideKeyboard() {
        try { InputMethodManager im = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE); im.hideSoftInputFromWindow(searchInput.getWindowToken(), 0); } catch (Exception ignored) {}
    }
    void toast(String msg) { Toast.makeText(this, msg, Toast.LENGTH_SHORT).show(); }

    // ====================== 自动更新 ======================

    /// 当前安装包版本号（build.gradle 里的 versionName）
    String appVersion() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception e) {
            return "0.0";
        }
    }

    /// 启动后自动检查一次（每 6 小时最多一次）；manual=true 时手动检查，会给反馈
    void checkUpdate(final boolean manual) {
        long last = prefs.getLong("update_checked_at", 0L);
        if (!manual && System.currentTimeMillis() - last < 6L * 3600L * 1000L) return;
        prefs.edit().putLong("update_checked_at", System.currentTimeMillis()).apply();
        if (manual) toast("正在检查更新…");
        final String version = appVersion();
        pool.execute(() -> {
            try {
                String url = accountBase() + "/api/app/latest?platform=android&version="
                        + Uri.encode(version);
                String body = httpGetText(url);
                JSONObject j = new JSONObject(body);
                final String latest = j.optString("version", "").trim();
                final String dl = j.optString("url", "").trim();
                final String notes = j.optString("notes", "").trim();
                ui.post(() -> {
                    if (latest.isEmpty()) {
                        if (manual) toast("还没有发布新版本");
                        return;
                    }
                    if (!versionNewer(latest, version)) {
                        if (manual) toast("已是最新版本（" + version + "）");
                        return;
                    }
                    new AlertDialog.Builder(MainActivity.this)
                            .setTitle("发现新版本 " + latest)
                            .setMessage((notes.isEmpty() ? "" : notes + "\n\n")
                                    + "当前版本 " + version + "，是否前往下载？")
                            .setPositiveButton("前往下载", (dd, ww) -> {
                                if (dl.isEmpty()) { toast("还没有下载地址"); return; }
                                try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(dl))); }
                                catch (Exception e) { toast("打开下载页失败: " + e.getMessage()); }
                            })
                            .setNegativeButton("稍后", null)
                            .show();
                });
            } catch (Exception e) {
                if (manual) ui.post(() -> toast("检查更新失败: " + e.getMessage()));
            }
        });
    }

    /// 版本号比较：0.2beta < 0.2（正式版更高），1.0 < 1.2
    static boolean versionNewer(String remote, String local) {
        int[] r = versionNumbers(remote), l = versionNumbers(local);
        int n = Math.max(r.length, l.length);
        for (int i = 0; i < n; i++) {
            int a = i < r.length ? r[i] : 0;
            int b = i < l.length ? l[i] : 0;
            if (a != b) return a > b;
        }
        return previewRank(remote) > previewRank(local);
    }

    static int[] versionNumbers(String v) {
        String s = v == null ? "" : v.toLowerCase(Locale.ROOT);
        java.util.List<Integer> out = new java.util.ArrayList<>();
        StringBuilder cur = new StringBuilder();
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (Character.isDigit(c)) cur.append(c);
            else if (cur.length() > 0) { out.add(Integer.parseInt(cur.toString())); cur.setLength(0); }
        }
        if (cur.length() > 0) out.add(Integer.parseInt(cur.toString()));
        int[] arr = new int[out.size()];
        for (int i = 0; i < arr.length; i++) arr[i] = out.get(i);
        return arr;
    }

    static int previewRank(String v) {
        String s = v == null ? "" : v.toLowerCase(Locale.ROOT);
        return (s.contains("beta") || s.contains("alpha") || s.contains("rc")) ? 0 : 1;
    }

    /// 简单 GET：返回响应文本（复用 HttpURLConnection，不引第三方库）
    String httpGetText(String url) throws Exception {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(10000);
        c.setReadTimeout(10000);
        c.setRequestProperty("Accept", "application/json");
        try {
            InputStream in = c.getInputStream();
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) > 0) bos.write(buf, 0, n);
            in.close();
            return new String(bos.toByteArray(), StandardCharsets.UTF_8);
        } finally {
            c.disconnect();
        }
    }

    // ====================== settings ======================

    /// 设置页里的分组卡片：深色圆角底、内部竖排
    LinearLayout settingsCard() {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(14), dp(12), dp(14), dp(12));
        card.setBackground(rounded(0x1CFFFFFF, 0x16FFFFFF, 16));
        return card;
    }

    TextView settingsLabel(String text) {
        TextView t = tv(text, 11, 0x8FFFFFFF, true);
        t.setLetterSpacing(0.1f);
        t.setPadding(dp(2), 0, 0, dp(8));
        return t;
    }

    /// 卡片底部的一排按钮：labels/权重一致摆放
    LinearLayout settingsRow(TextView... btns) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        for (int i = 0; i < btns.length; i++) {
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, dp(40), 1);
            if (i > 0) lp.leftMargin = dp(8);
            btns[i].setLayoutParams(lp);
            row.addView(btns[i]);
        }
        return row;
    }

    /// 卡片里的一行说明：左边标签，右边值
    LinearLayout settingsLine(String label, String value, int valueColor) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(2), dp(2), dp(2), dp(2));
        TextView l = tv(label, 12, 0x99FFFFFF, false);
        row.addView(l, new LinearLayout.LayoutParams(-2, -2));
        TextView v = tv(value, 12, valueColor, false);
        v.setGravity(Gravity.END);
        v.setSingleLine(true);
        v.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        LinearLayout.LayoutParams vlp = new LinearLayout.LayoutParams(0, -2, 1);
        vlp.leftMargin = dp(10);
        row.addView(v, vlp);
        return row;
    }

    void showSettings() {
        final String session = prefs.getString(KEY_SESSION, "").trim();
        final boolean loggedIn = !session.isEmpty();
        final String login = prefs.getString(KEY_LOGIN, "").trim();

        ScrollView sv = new ScrollView(this);
        sv.setVerticalScrollBarEnabled(false);
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(16), dp(2), dp(16), dp(8));
        sv.addView(box, new LinearLayout.LayoutParams(-1, -2));

        // ── 头部：应用名 + 版本 + 登录状态标签
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout titles = new LinearLayout(this);
        titles.setOrientation(LinearLayout.VERTICAL);
        titles.addView(tv("潇潇乐", 20, 0xFFFFFFFF, true));
        titles.addView(tv("手机遥控 · 电脑端网易云", 11, 0x80FFFFFF, false));
        head.addView(titles, new LinearLayout.LayoutParams(0, -2, 1));
        TextView stateTag = tv(loggedIn ? "已登录" : "未登录", 11,
                loggedIn ? 0xFF6BE3A6 : 0x99FFFFFF, true);
        stateTag.setGravity(Gravity.CENTER);
        stateTag.setPadding(dp(11), dp(5), dp(11), dp(5));
        stateTag.setBackground(loggedIn
                ? rounded(0x2A6BE3A6, 0x666BE3A6, 22)
                : rounded(0x1AFFFFFF, 0x22FFFFFF, 22));
        head.addView(stateTag);
        LinearLayout.LayoutParams headLp = new LinearLayout.LayoutParams(-1, -2);
        headLp.bottomMargin = dp(14);
        box.addView(head, headLp);

        // ── 账号
        LinearLayout accountCard = settingsCard();
        accountCard.addView(settingsLabel("账号"));
        accountCard.addView(settingsLine("GitHub",
                loggedIn ? (login.isEmpty() ? "已登录" : login) : "未登录",
                loggedIn ? 0xFF6BE3A6 : 0x88FFFFFF));
        TextView accountHint = tv("手机端只需要登录 GitHub，不用填 IP 和口令；登录后自动带出账号下全部设备。",
                11, 0x80FFFFFF, false);
        accountHint.setPadding(dp(2), dp(6), dp(2), dp(10));
        accountCard.addView(accountHint);
        TextView loginBtn = textBtn(loggedIn ? "重新登录" : "GitHub 登录", 13, 0xFF3A2C55, 0xFFFFFFFF);
        if (loggedIn) {
            TextView logoutBtn = textBtn("退出登录", 13, 0x14FFFFFF, 0xCCFFFFFF);
            accountCard.addView(settingsRow(loginBtn, logoutBtn));
            box.addView(accountCard, cardLp());

            // ── 当前设备
            LinearLayout deviceCard = settingsCard();
            String devName = prefs.getString(KEY_DEVICE_NAME, "").trim();
            String devType = prefs.getString(KEY_DEVICE_TYPE, "").trim();
            String devBase = prefs.getString(KEY_BASE, "").trim();
            deviceCard.addView(settingsLabel("当前设备"));
            LinearLayout nameRow = new LinearLayout(this);
            nameRow.setOrientation(LinearLayout.HORIZONTAL);
            nameRow.setGravity(Gravity.CENTER_VERTICAL);
            TextView nameTv = tv(devName.isEmpty() ? "还没有选中设备" : devName, 16, 0xFFFFFFFF, true);
            nameTv.setSingleLine(true);
            nameTv.setEllipsize(TextUtils.TruncateAt.END);
            nameRow.addView(nameTv, new LinearLayout.LayoutParams(0, -2, 1));
            if (!devType.isEmpty()) {
                TextView typeTag = tv(devType, 11, 0xCCFFFFFF, true);
                typeTag.setGravity(Gravity.CENTER);
                typeTag.setPadding(dp(9), dp(4), dp(9), dp(4));
                typeTag.setBackground(rounded(0x1AFFFFFF, 0x22FFFFFF, 20));
                LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(-2, -2);
                tlp.leftMargin = dp(8);
                nameRow.addView(typeTag, tlp);
            }
            deviceCard.addView(nameRow);
            TextView addr = tv(devBase.isEmpty() ? "登录后自动同步公网地址" : devBase, 11, 0x77FFFFFF, false);
            addr.setSingleLine(true);
            addr.setEllipsize(TextUtils.TruncateAt.MIDDLE);
            addr.setPadding(dp(2), dp(4), dp(2), dp(10));
            deviceCard.addView(addr);
            TextView switchBtn = textBtn("切换设备", 13, 0x22FFFFFF, 0xFFFFFFFF);
            TextView renameBtn = textBtn("改设备名", 13, 0x14FFFFFF, 0xCCFFFFFF);
            deviceCard.addView(settingsRow(switchBtn, renameBtn));
            box.addView(deviceCard, cardLp());

            // ── 外观
            LinearLayout lookCard = settingsCard();
            lookCard.addView(settingsLabel("外观"));
            TextView pickWall = textBtn("选择壁纸", 13, 0x22FFFFFF, 0xFFFFFFFF);
            TextView clearWall = textBtn("默认壁纸", 13, 0x14FFFFFF, 0xCCFFFFFF);
            lookCard.addView(settingsRow(pickWall, clearWall));
            box.addView(lookCard, cardLp());

            // ── 版本
            LinearLayout verCard = settingsCard();
            verCard.addView(settingsLabel("版本"));
            verCard.addView(settingsLine("当前版本", appVersion(), 0xCCFFFFFF));
            TextView updateBtn = textBtn("检查更新", 13, 0x22FFFFFF, 0xFFFFFFFF);
            LinearLayout.LayoutParams ulp = new LinearLayout.LayoutParams(-1, dp(40));
            ulp.topMargin = dp(10);
            updateBtn.setLayoutParams(ulp);
            verCard.addView(updateBtn);
            box.addView(verCard, cardLp());

            loginBtn.setOnClickListener(v -> { d0.dismiss(); startGithubLogin(); });
            logoutBtn.setOnClickListener(v -> { d0.dismiss(); logoutGithub(); });
            switchBtn.setOnClickListener(v -> { d0.dismiss(); showDevicePicker(); });
            renameBtn.setOnClickListener(v -> {
                String id = prefs.getString(KEY_DEVICE_ID, "").trim();
                if (id.isEmpty()) { toast("还没有选中设备"); return; }
                d0.dismiss();
                showRenameDialog(id, prefs.getString(KEY_DEVICE_NAME, "").trim());
            });
            pickWall.setOnClickListener(v -> {
                d0.dismiss();
                Intent it = new Intent(Intent.ACTION_OPEN_DOCUMENT);
                it.addCategory(Intent.CATEGORY_OPENABLE);
                it.setType("image/*");
                startActivityForResult(it, 1001);
            });
            clearWall.setOnClickListener(v -> {
                prefs.edit().remove("wallpaper").apply();
                wallpaperView.setVisibility(View.GONE);
                wallpaperView.setImageDrawable(null);
                mainBg.setVisibility(View.VISIBLE);
                d0.dismiss();
            });
            updateBtn.setOnClickListener(v -> checkUpdate(true));
        } else {
            TextView loginOnly = textBtn("用 GitHub 登录", 13, 0xFF3A2C55, 0xFFFFFFFF);
            accountCard.addView(loginOnly);
            box.addView(accountCard, cardLp());
            loginOnly.setOnClickListener(v -> { d0.dismiss(); startGithubLogin(); });

            LinearLayout verCard = settingsCard();
            verCard.addView(settingsLabel("版本"));
            verCard.addView(settingsLine("当前版本", appVersion(), 0xCCFFFFFF));
            TextView updateBtn = textBtn("检查更新", 13, 0x22FFFFFF, 0xFFFFFFFF);
            LinearLayout.LayoutParams ulp = new LinearLayout.LayoutParams(-1, dp(40));
            ulp.topMargin = dp(10);
            updateBtn.setLayoutParams(ulp);
            verCard.addView(updateBtn);
            box.addView(verCard, cardLp());
            updateBtn.setOnClickListener(v -> checkUpdate(true));
        }

        AlertDialog d = new AlertDialog.Builder(this)
                .setView(sv)
                .setNegativeButton("关闭", null).create();
        d0 = d;
        d.show();
        if (d.getWindow() != null) {
            d.getWindow().setBackgroundDrawable(rounded(0xFF16131F, 0x33FFFFFF, 20));
            d.getWindow().setLayout(dp(360), -2);
            d.getWindow().setDimAmount(0.6f);
        }
    }

    AlertDialog d0;

    LinearLayout.LayoutParams cardLp() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.bottomMargin = dp(10);
        return lp;
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == 1001 && resultCode == RESULT_OK && data != null && data.getData() != null) {
            Uri uri = data.getData();
            try {
                getContentResolver().takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION);
            } catch (Exception ignored) {}
            prefs.edit().putString("wallpaper", uri.toString()).apply();
            applyWallpaper(uri);
        }
    }

    void loadWallpaper() {
        String saved = prefs.getString("wallpaper", "");
        if (!saved.isEmpty()) {
            try { applyWallpaper(Uri.parse(saved)); } catch (Exception ignored) {}
        }
    }

    void applyWallpaper(Uri uri) {
        try {
            wallpaperView.setImageURI(null);
            wallpaperView.setImageURI(uri);
            wallpaperView.setVisibility(View.VISIBLE);
            mainBg.setVisibility(View.GONE);
        } catch (Exception e) {
            wallpaperView.setVisibility(View.GONE);
            mainBg.setVisibility(View.VISIBLE);
        }
    }

    // ====================== adapters ======================

    class SearchAdapter extends BaseAdapter {
        public int getCount() { return searchItems.size(); }
        public Object getItem(int i) { return searchItems.get(i); }
        public long getItemId(int i) { return i; }
        public View getView(int pos, View convertView, ViewGroup parent) {
            LinearLayout row = new LinearLayout(MainActivity.this);
            row.setOrientation(LinearLayout.HORIZONTAL); row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(dp(4), dp(8), dp(4), dp(8));
            CoverView cv = new CoverView(MainActivity.this);
            SearchItem s = searchItems.get(pos);
            cv.setCover(highRes(s.cover));
            row.addView(cv, new LinearLayout.LayoutParams(dp(48), dp(48)));
            LinearLayout txt = new LinearLayout(MainActivity.this); txt.setOrientation(LinearLayout.VERTICAL);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = dp(10);
            row.addView(txt, lp);
            TextView title = tv(s.title + (s.vip ? "  VIP" : ""), 15, Color.WHITE, true);
            title.setSingleLine(true); title.setEllipsize(TextUtils.TruncateAt.END);
            TextView artist = tv(s.artist + (s.dur.isEmpty() ? "" : " · " + s.dur), 12, 0x99FFFFFF, false);
            artist.setSingleLine(true); artist.setEllipsize(TextUtils.TruncateAt.END);
            txt.addView(title); txt.addView(artist);
            return row;
        }
    }

    class TrackAdapter extends BaseAdapter {
        public int getCount() { return tracks.size(); }
        public Object getItem(int i) { return tracks.get(i); }
        public long getItemId(int i) { return i; }
        public View getView(int pos, View convertView, ViewGroup parent) {
            LinearLayout row = new LinearLayout(MainActivity.this);
            row.setOrientation(LinearLayout.HORIZONTAL); row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(dp(4), dp(7), dp(4), dp(7));
            CoverView cv = new CoverView(MainActivity.this);
            TrackItem t = tracks.get(pos);
            cv.setCover(highRes(t.cover));
            row.addView(cv, new LinearLayout.LayoutParams(dp(46), dp(46)));
            LinearLayout txt = new LinearLayout(MainActivity.this); txt.setOrientation(LinearLayout.VERTICAL);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, -2, 1); lp.leftMargin = dp(10);
            row.addView(txt, lp);
            TextView title = tv(t.title.isEmpty() ? "未知歌曲" : t.title, 15, Color.WHITE, true);
            title.setSingleLine(true); title.setEllipsize(TextUtils.TruncateAt.END);
            TextView artist = tv(t.artist + (t.dur.isEmpty() ? "" : " · " + t.dur), 12, 0x99FFFFFF, false);
            artist.setSingleLine(true); artist.setEllipsize(TextUtils.TruncateAt.END);
            txt.addView(title); txt.addView(artist);
            return row;
        }
    }

    // ====================== image loading ======================

    static class ImageCache {
        static final LruCache<String, Bitmap> CACHE = new LruCache<String, Bitmap>(260) {
            protected int sizeOf(String k, Bitmap b) { return b == null ? 0 : b.getByteCount() / 1024; }
        };
        static final Map<String, List<Callback>> WAITERS = new HashMap<>();
        static ExecutorService IMG = Executors.newFixedThreadPool(3);
        interface Callback { void onBitmap(Bitmap b); }
        static Bitmap get(String url) { return url == null ? null : CACHE.get(url); }
        static void load(String url, Callback cb) {
            if (url == null || url.isEmpty()) { cb.onBitmap(null); return; }
            Bitmap b = CACHE.get(url);
            if (b != null) { cb.onBitmap(b); return; }
            synchronized (WAITERS) {
                List<Callback> waiters = WAITERS.get(url);
                if (waiters != null) { waiters.add(cb); return; }
                waiters = new ArrayList<>();
                waiters.add(cb);
                WAITERS.put(url, waiters);
            }
            IMG.execute(() -> {
                Bitmap out = null;
                try {
                    HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
                    c.setConnectTimeout(7000); c.setReadTimeout(12000);
                    c.setRequestProperty("User-Agent", "Mozilla/5.0");
                    if (c.getResponseCode() == 200) {
                        byte[] bytes = readBytes(c.getInputStream());
                        out = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                        if (out != null && Math.max(out.getWidth(), out.getHeight()) > 900) {
                            float scale = 900f / Math.max(out.getWidth(), out.getHeight());
                            Bitmap scaled = Bitmap.createScaledBitmap(out, Math.round(out.getWidth() * scale), Math.round(out.getHeight() * scale), true);
                            if (scaled != out) out.recycle();
                            out = scaled;
                        }
                        if (out != null) CACHE.put(url, out);
                    }
                } catch (Exception ignored) {}
                final List<Callback> callbacks;
                synchronized (WAITERS) { callbacks = WAITERS.remove(url); }
                final Bitmap result = out;
                if (callbacks != null && !callbacks.isEmpty()) {
                    new Handler(Looper.getMainLooper()).post(() -> {
                        for (Callback c : callbacks) c.onBitmap(result);
                    });
                }
            });
        }
        static byte[] readBytes(InputStream is) throws IOException {
            if (is == null) return new byte[0];
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] b = new byte[8192]; int n;
            while ((n = is.read(b)) > 0) bos.write(b, 0, n);
            return bos.toByteArray();
        }
    }

    static class CoverView extends View {
        Bitmap bitmap; String url = ""; int seed = 0;
        Paint bmpPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Paint gradPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Path clip = new Path();
        public CoverView(Context c) { super(c); bmpPaint.setFilterBitmap(true); textPaint.setTextAlign(Paint.Align.CENTER); textPaint.setColor(0xCCFFFFFF); }
        public void setCover(String u) {
            if (u == null) u = "";
            if (u.equals(url)) { if (bitmap == null) { Bitmap b = ImageCache.get(u); if (b != null) { bitmap = b; invalidate(); } } return; }
            url = u; bitmap = ImageCache.get(u); seed = u.hashCode(); invalidate();
            final String target = u;
            if (bitmap == null) ImageCache.load(target, b -> {
                if (url.equals(target) && b != null) { bitmap = b; invalidate(); }
            });
        }
        @Override protected void onDraw(Canvas canvas) {
            int w = getWidth(), h = getHeight(); if (w == 0 || h == 0) return;
            float r = Math.min(w, h) * 0.06f;
            clip.reset(); clip.addRoundRect(0, 0, w, h, r, r, Path.Direction.CW); canvas.save(); canvas.clipPath(clip);
            if (bitmap != null) {
                float scale = Math.max(w / (float) bitmap.getWidth(), h / (float) bitmap.getHeight());
                float dw = bitmap.getWidth() * scale, dh = bitmap.getHeight() * scale;
                canvas.drawBitmap(bitmap, (w - dw) / 2, (h - dh) / 2, bmpPaint);
            } else {
                int c1 = Color.HSVToColor(new float[]{(Math.abs(seed) % 360), 0.55f, 0.55f});
                int c2 = Color.HSVToColor(new float[]{((Math.abs(seed) / 7) % 360), 0.65f, 0.35f});
                gradPaint.setShader(new LinearGradient(0, 0, w, h, c1, c2, Shader.TileMode.CLAMP));
                canvas.drawRect(0, 0, w, h, gradPaint);
                textPaint.setTextSize(Math.min(w, h) * 0.34f);
                canvas.drawText("♪", w / 2f, h / 2f + Math.min(w, h) * 0.12f, textPaint);
            }
            canvas.restore();
            Paint border = new Paint(Paint.ANTI_ALIAS_FLAG); border.setStyle(Paint.Style.STROKE); border.setStrokeWidth(1); border.setColor(0x22FFFFFF);
            canvas.drawRoundRect(0, 0, w, h, r, r, border);
        }
    }

    static class PlayerBackgroundView extends View {
        Bitmap bitmap; String url = "";
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        Paint grad = new Paint(Paint.ANTI_ALIAS_FLAG);
        public PlayerBackgroundView(Context c) { super(c); paint.setFilterBitmap(true); }
        public void setCover(String u) {
            if (u == null) u = "";
            if (u.equals(url)) return;
            url = u; bitmap = ImageCache.get(u); invalidate();
            final String target = u;
            if (bitmap == null) ImageCache.load(target, b -> { if (url.equals(target) && b != null) { bitmap = b; invalidate(); } });
        }
        @Override protected void onDraw(Canvas canvas) {
            int w = getWidth(), h = getHeight(); if (w == 0 || h == 0) return;
            canvas.drawColor(0xFF160F27);
            if (bitmap != null) {
                float scale = Math.max(w / (float) bitmap.getWidth(), h / (float) bitmap.getHeight()) * 1.35f;
                int dw = Math.round(bitmap.getWidth() * scale), dh = Math.round(bitmap.getHeight() * scale);
                paint.setAlpha(105);
                canvas.drawBitmap(bitmap, (w - dw) / 2, (h - dh) / 2, paint);
            }
            grad.setShader(new LinearGradient(0, 0, 0, h, 0x442A1740, 0xE60C0818, Shader.TileMode.CLAMP));
            canvas.drawRect(0, 0, w, h, grad);
        }
    }
}
