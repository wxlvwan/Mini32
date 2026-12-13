#include "mini.h"
#include <stdio.h>
#include <string.h>

LoginAction loginClick(LoginStatus shown, LoginStatus current) {
    // A change in System Settings while the menu is open invalidates the click.
    if (shown != current) return LOGIN_REFRESH;
    switch (current) {
        case LOGIN_OFF: return LOGIN_ENABLE;
        case LOGIN_ON: return LOGIN_DISABLE;
        case LOGIN_PENDING: return LOGIN_SETTINGS;
        case LOGIN_UNAVAILABLE: return LOGIN_ENABLE; // one explicit attempt, no retries
    }
    return LOGIN_REFRESH;
}

// Keep existing keys and product/serial suffixes stable across releases.
const Profile profiles[PROFILE_COUNT] = {
    [PROFILE_IPAD]     = {"ipad",     "iPad", 1584, 1100, 2},
    [PROFILE_HUAWEI]   = {"huawei",   "华为", 1920, 1280, 1},
    [PROFILE_SHENZHOU] = {"shenzhou", "神舟", 1920, 1080, 3},
    [PROFILE_SHENZHOU_900] = {"shenzhou-900", "神舟 900p", 1600, 900, 4},
    // Preserve 36:25 and 3:2 exactly, with 2x pixel dimensions divisible by 8.
    [PROFILE_IPAD_900] = {"ipad-900", "iPad 大字", 1296, 900, 5},
    [PROFILE_HUAWEI_1064] = {"huawei-1064", "华为 大字", 1596, 1064, 6},
};
bool profileForKey(const char *key, size_t len, ProfileID *id) {
    for (unsigned i = 0; i < PROFILE_COUNT; ++i) {
        if (len == strlen(profiles[i].key) && !memcmp(key, profiles[i].key, len)) {
            *id = (ProfileID)i;
            return true;
        }
    }
    return false;
}

bool placeholder(Screen s) {
    // A heuristic, never a general test for virtual displays.
    return s.id && s.vendor == 0x756e6b6e && s.model == 0x76697274 &&
           s.serial == 0 && !s.mirror;
}
bool allowed(Snapshot s) {
    return s.ok && (!s.n || (s.n == 1 && placeholder(s.list[0])));
}
static bool validHostIdentity(Screen s) {
    return s.vendor && s.vendor != MINI_VENDOR && s.vendor != 0x756e6b6e &&
           s.model != 0x76697274;
}
static bool hostCandidate(Screen s) {
    return validHostIdentity(s) && s.id && s.active && s.main && !s.mirror;
}
static bool sameHost(Screen s, Screen host) {
    return (!host.id || s.id == host.id) &&
           s.vendor == host.vendor && s.model == host.model && s.serial == host.serial;
}
static bool matchesHost(Screen s, Screen host) {
    return hostCandidate(s) && sameHost(s, host);
}
bool canCreate(const Snapshot *v, Screen host) {
    if (!host.vendor) return allowed(*v);
    return v->ok && v->n == 1 && matchesHost(v->list[0], host);
}
bool canToggleCoexist(const Mini *m) {
    return m->phase == IDLE && !m->restore && (m->host.vendor ||
           (m->view.ok && m->view.n == 1 && hostCandidate(m->view.list[0])));
}
// Never persist a CoreGraphics display ID. It is valid only for this session.
bool encodeRestore(char out[RESTORE_CAP], ProfileID id, Screen host, bool mirrored) {
    if (mirrored && !host.vendor) return false;
    if ((unsigned)id >= PROFILE_COUNT || (host.vendor && !validHostIdentity(host))) return false;
    int n = host.vendor ?
        snprintf(out, RESTORE_CAP, "%s:%08x:%08x:%08x:%s", mirrored ? "mi" : "co", host.vendor, host.model,
                 host.serial, profiles[id].key) :
        snprintf(out, RESTORE_CAP, "%s", profiles[id].key);
    return n > 0 && n < RESTORE_CAP;
}
bool decodeRestore(const char *key, size_t len, ProfileID *id, Screen *host, bool *mirrored) {
    if (len >= RESTORE_CAP) return false;
    Screen parsed = {0};
    bool pair = len >= 3 && !memcmp(key, "mi:", 3);
    ProfileID choice = PROFILE_HUAWEI; // original empty flag
    if (len && !profileForKey(key, len, &choice)) {
        char buf[RESTORE_CAP] = {0}, canonical[RESTORE_CAP];
        int offset = 0;
        memcpy(buf, key, len);
        if (sscanf(buf, pair ? "mi:%8x:%8x:%8x:%n" : "co:%8x:%8x:%8x:%n", &parsed.vendor, &parsed.model,
                   &parsed.serial, &offset) != 3 || !offset || (size_t)offset >= len ||
            !validHostIdentity(parsed) || !profileForKey(key+offset, len-offset, &choice) ||
            !encodeRestore(canonical, choice, parsed, pair) || strlen(canonical) != len ||
            memcmp(key, canonical, len)) return false;
    }
    *id = choice;
    *host = parsed;
    *mirrored = pair;
    return true;
}
static Screen ownedScreen(const Mini *m) {
    if (m->owned && m->view.ok)
        for (unsigned i = 0; i < m->view.n; ++i)
            if (m->view.list[i].id == m->owned) return m->view.list[i];
    return (Screen){0};
}
bool canToggleRestore(const Mini *m) {
    if (m->phase == IDLE) return m->restore;
    return m->phase == LIVE && m->problemSince < 0 &&
           (m->restore || exactRate(ownedScreen(m)));
}
bool exactSize(Screen s, ProfileID id) {
    const Profile *p = &profiles[id];
    return s.w == p->w && s.h == p->h && s.pw == SCALE*p->w && s.ph == SCALE*p->h;
}
bool exactRate(Screen s) { return s.hz >= HZ - 0.1 && s.hz <= HZ + 0.1; }
static bool shenzhou(ProfileID id) {
    return id == PROFILE_SHENZHOU || id == PROFILE_SHENZHOU_900;
}
static bool useOriginal(Screen host, ProfileID id) {
    return host.vendor && shenzhou(id) && exactSize(host, id) && exactRate(host);
}
// A protected host must never fall through to the old Shenzhou mirror.
bool directOnly(Screen host, ProfileID id) {
    return host.vendor && shenzhou(id) && (host.hisense ||
           (host.pw == 3840 && host.ph == 2160) || (host.pw == 3200 && host.ph == 1800));
}
static bool safeRate(Screen host, ProfileID id) {
    return !directOnly(host, id) || exactRate(host);
}
static bool sameMode(Screen a, Screen b) {
    return a.w == b.w && a.h == b.h && a.pw == b.pw && a.ph == b.ph &&
           a.hz >= b.hz - 0.02 && a.hz <= b.hz + 0.02;
}
static bool originalReady(const Snapshot *v, Screen original) {
    return original.vendor && canCreate(v, original) && !v->list[0].mirrorOf &&
           original.w && original.h && original.pw && original.ph && original.hz > 0 &&
           v->list[0].hz > 0 && sameMode(v->list[0], original);
}
// Permit only the two verified starting sizes on the user's HISENSE.
bool canChangeMode(const Snapshot *v, Screen original, ProfileID id) {
    if (!shenzhou(id) || !original.id || !original.hisense ||
        !originalReady(v, original) || !v->list[0].hisense) return false;
    ProfileID other = id == PROFILE_SHENZHOU ? PROFILE_SHENZHOU_900 : PROFILE_SHENZHOU;
    return useOriginal(original, other) && useOriginal(v->list[0], other) &&
           original.modeID == v->list[0].modeID;
}
int modeScore(Screen option, ProfileID id, bool usable, bool interlaced, double originalHz) {
    if (!shenzhou(id) || !usable || interlaced || !exactSize(option, id) || !exactRate(option))
        return 0;
    // Prefer retaining the exact input cadence, then nominal 60 over 59.94.
    if (option.hz >= originalHz - 0.005 && option.hz <= originalHz + 0.005) return 3;
    return option.hz >= 59.995 && option.hz <= 60.005 ? 2 : 1;
}
UndoAction undoAction(const Snapshot *v, Screen original, const ModeChange *change, bool immediate) {
    if (!change->saved || !original.id || !original.hisense || !canCreate(v, original) ||
        !v->list[0].hisense || v->list[0].mirrorOf) return UNDO_UNSAFE;
    Screen s = v->list[0];
    if (sameMode(s, original) && s.modeID == original.modeID) return UNDO_ALREADY;
    // During the synchronous post-write check also undo an incorrect readback.
    // Later never overwrite another program's or the user's new mode.
    if (immediate || (s.modeID == change->target.modeID &&
        (s.modeID || (s.w == change->target.w && s.h == change->target.h))))
        return UNDO_APPLY;
    return UNDO_UNSAFE;
}
// The last read in the backend must agree with the verified baseline, too.
bool canSubmit(const Snapshot *v, Screen original, ProfileID id) {
    if ((unsigned)id >= PROFILE_COUNT || !canCreate(v, original)) return false;
    if (!original.vendor) return true;
    Screen current = v->list[0];
    return !current.mirrorOf && sameMode(current, original) &&
           !directOnly(original, id) && !directOnly(current, id) &&
           !useOriginal(original, id) && !useOriginal(current, id);
}
const char *phaseName(Phase p) {
    static const char *names[] = {"待机", "即将恢复", "切换中", "核验中", "待确认", "保持中", "等待主屏稳定", "直用主屏", "核验主屏", "主屏待确认", "等待无头接管", "等待海信接管", "直用海信"};
    return names[p];
}
void formatScreen(Screen s, char *out, size_t len) {
    char rate[48] = "刷新率未知";
    if (s.hz > 0) snprintf(rate, sizeof rate, "%.2f Hz", s.hz);
    snprintf(out, len, "#%u%s%s%s  %zu×%zu  /  %zu×%zu px  %s%s",
        s.id, s.main ? " 主屏" : "", s.active ? "" : " 非活动",
        s.mirror ? " 镜像" : "", s.w, s.h, s.pw, s.ph, rate,
        placeholder(s) ? "  疑似占位" : "");
    if (s.mirrorOf && len) {
        size_t used = strlen(out);
        snprintf(out+used, len-used, "  来源 #%u", s.mirrorOf);
    }
}
static bool save(Mini *m, bool flag) {
    if (m->restore == flag) return true;
    if (!m->io.save(flag, m->profile, m->host, m->mirrored)) {
        m->note = "无法更改虚拟屏恢复设置，请检查文件权限";
        return false;
    }
    m->restore = flag;
    return true;
}
static const char *undoMode(Mini *m, bool immediate) {
    if (!m->change.saved) return NULL;
    const char *error = m->io.restoreMode(m->host, &m->change, immediate);
    m->change = (ModeChange){0};
    return error;
}
static void reset(Mini *m, const char *why, bool forget) {
    bool changed = m->change.saved != NULL;
    const char *error = undoMode(m, false);
    if (changed) {
        if (error) why = error;
        else if (!m->diagnostic[0]) why = "已恢复原主屏分辨率";
        if (m->diagnostic[0] || error) {
            size_t used = strlen(m->diagnostic);
            snprintf(m->diagnostic+used, sizeof m->diagnostic-used, "%s%s",
                     used ? " | " : "", error ? error : "已恢复原主屏分辨率");
        }
    }
    if (m->owned) m->io.drop();
    m->owned = 0;
    m->retiring = 0;
    m->phase = IDLE;
    m->settleUntil = 0;
    m->stableSamples = 0;
    m->automatic = false;
    m->takeover = false;
    m->linkedTV = m->sampleMode = (Screen){0};
    m->resumeRestore = false;
    memset(m->confirmed, 0, sizeof m->confirmed);
    m->problemSince = -1;
    m->note = why;
    if (forget) save(m, false);
    if (!m->restore) {
        m->host = (Screen){0};
        m->mirrored = false;
    }
    m->view = m->io.scan();
}
// Keep the result of the failed scan, not just the desktop after cleanup.
// No device serials, filenames, screen contents or external logging.
static void failed(Mini *m, const char *why) {
    Screen pinned = m->host;
    bool keepChoice = pinned.vendor && !m->takeover &&
                      !(m->hotplug && pinned.hisense && allowed(m->view)) && !m->automatic &&
                      m->phase != LIVE && m->phase != DIRECT && m->phase != TV_ONLY;
    const Profile *p = &profiles[m->profile];
    char *out = m->diagnostic;
    size_t cap = sizeof m->diagnostic;
    snprintf(out, cap, "%s · %s · %s · %s | %s | 目标 %u×%u / %u×%u px %d Hz"
             " | 原主屏 #%u · 新屏 #%u · 待离线 #%u | %s %u",
             pinned.vendor ? "共存" : "无头", p->name, m->takeover ? "HDMI 接管" : m->automatic ? "自动" : "手动",
             m->phase == IDLE || m->phase == COUNTDOWN ? "创建" : phaseName(m->phase),
             why, p->w, p->h, p->w*SCALE, p->h*SCALE, HZ,
             pinned.id, m->owned, m->retiring, m->view.ok ? "在线" : "读取失败", m->view.n);
    if (directOnly(pinned, m->profile)) {
        size_t used = strlen(out);
        snprintf(out+used, cap-used, " | 海信识别 %s · 原模式 %zu×%zu / %zu×%zu px %.2f Hz",
                 pinned.hisense ? "是" : "否", pinned.w, pinned.h, pinned.pw, pinned.ph, pinned.hz);
    }
    for (unsigned i=0; m->view.ok && i<m->view.n && i<4; ++i) {
        char line[256];
        formatScreen(m->view.list[i], line, sizeof line);
        size_t used = strlen(out);
        snprintf(out+used, cap-used, " | %s", line);
    }
    if (m->takeover) {
        size_t used = strlen(out);
        snprintf(out+used, cap-used, " | 海信原编号 #%u · 连续采样 %u 次",
                 m->linkedTV.id, m->stableSamples);
    }
    reset(m, why, true);
    // This is a session choice only. canCreate still rechecks the entire
    // original identity on every selection, including after hot-plug.
    if (keepChoice) m->host = pinned;
}
static bool targetReady(const Mini *m) {
    if (m->phase == TV_ONLY)
        return originalReady(&m->view, m->host) && m->view.list[0].hisense;
    const Screen expected = m->change.saved ? m->change.target : m->host;
    return originalReady(&m->view, expected) && useOriginal(m->view.list[0], m->profile) &&
           (!m->change.saved || (m->view.list[0].hisense &&
                                  m->view.list[0].modeID == expected.modeID));
}
static void startMode(Mini *m, double now) {
    m->resumeRestore = false;
    if (m->automatic) {
        failed(m, "神舟主屏分辨率仅限手动切换，不自动恢复");
        return;
    }
    if (!canChangeMode(&m->view, m->host, m->profile) || !m->io.changeMode || !m->io.restoreMode) {
        failed(m, "未确认海信主屏或起始模式，未切换，未创建虚拟屏");
        return;
    }
    m->phase = MODE_CHECK;
    const char *error = m->io.changeMode(m->host, m->profile, &m->change);
    m->view = m->io.scan();
    if (error || !m->change.saved || !targetReady(m)) {
        // The synchronous setter may report an error after a partial change.
        const char *undo = undoMode(m, true);
        failed(m, undo ? undo : error ? error : "主屏实际模式不符，已撤销切换");
        return;
    }
    m->note = "已临时切换海信，正在复核 HiDPI 和刷新率";
    m->deadline = now + CHECK_SEC;
}
// Only one path reaches the create callback. DIRECT never owns a CG object.
static void startReady(Mini *m, double now) {
    ProfileID id = m->profile;
    if (m->phase == STABILIZING) {
        m->view = m->io.scan();
        if (!originalReady(&m->view, m->host)) {
            failed(m, "切换前原主屏状态改变，已取消");
            return;
        }
        Screen current = m->view.list[0];
        if (useOriginal(current, id)) {
            m->host = current;
            m->mirrored = m->automatic = m->resumeRestore = false;
            m->phase = DIRECT;
            m->note = "原主屏已符合目标 HiDPI，直接使用，无需保留";
            return;
        }
        if (useOriginal(m->host, id)) {
            failed(m, "原主屏刷新率已偏离目标，已取消");
            return;
        }
        if (directOnly(m->host, id) || directOnly(current, id)) {
            startMode(m, now);
            return;
        }
    }
    if (!canSubmit(&m->view, m->host, id)) {
        failed(m, "主屏模式已改变，未创建虚拟屏");
        return;
    }
    const char *error = NULL;
    m->owned = m->io.create(id, m->host, &error);
    if (!m->owned || m->owned == m->host.id) {
        m->view = m->io.scan();
        // A failed init may still have created a partial object. reset()
        // handles the non-zero ID case, including a conflicting ID.
        if (!m->owned) m->io.drop();
        failed(m, error ? error : "虚拟屏编号无效或与原主屏冲突");
        return;
    }
    m->settleUntil = m->host.vendor && !m->automatic ? now + SETTLE_SEC : 0;
    m->phase = CHECKING;
    m->note = m->host.vendor ? "正在核验 HiDPI 和显示方式，无需点击" : "等待唯一活动屏与目标模式";
    m->deadline = now + CHECK_SEC;
    m->problemSince = -1;
    m->view = m->io.scan();
}
static bool sampledLongEnough(Mini *m, double now) {
    // The one-second timer may be delayed or a queued input may be duplicated.
    if (!m->stableSamples || now < m->lastSample || now - m->lastSample > 1.8) {
        m->stableSince = m->lastSample = now;
        m->stableSamples = 1;
    } else if (now - m->lastSample >= 0.5) {
        m->lastSample = now;
        ++m->stableSamples;
    }
    return m->stableSamples >= 3 && m->lastSample - m->stableSince >= HOST_STABLE_SEC;
}
static void sampleHost(Mini *m, double now) {
    const Snapshot *v = &m->view;
    if (!v->ok || v->n != 1 || !sameHost(v->list[0], m->host)) {
        failed(m, "等待稳定时原主屏离线、换屏或多出屏幕，已取消");
        return;
    }
    if (now >= m->deadline) {
        failed(m, "原主屏未在 10 秒内恢复并稳定，未创建虚拟屏");
        return;
    }
    if (!safeRate(m->host, m->profile) || !safeRate(v->list[0], m->profile)) {
        m->stableSamples = 0;
        m->note = "等待确认主屏为 60 Hz";
        return;
    }
    if (!originalReady(v, m->host)) {
        m->stableSamples = 0;
        m->note = "等待原主屏恢复原分辨率、刷新率并解除镜像";
        return;
    }
    m->note = "正在核对原主屏，连续稳定 3 秒后继续，可点停止";
    if (sampledLongEnough(m, now)) startReady(m, now);
}

static void begin(Mini *m, ProfileID id, bool automatic, double now) {
    bool switching = m->phase == SWITCHING;
    // Clear old recovery before waiting; cancel/quit must not start it later.
    if (!save(m, false)) { m->phase = IDLE; return; }
    m->diagnostic[0] = 0;
    m->profile = id;
    m->automatic = automatic;
    if (!automatic) m->mirrored = false;
    m->retiring = 0;
    m->problemSince = -1;
    m->view = m->io.scan();
    if (!canCreate(&m->view, m->host)) {
        failed(m, m->host.vendor ? "原主屏不匹配，未创建虚拟屏" :
               "屏幕在线或状态不明，未创建");
        return;
    }
    // Never replace the pre-mirror baseline with a transitional TV mode.
    if (m->host.vendor && !switching && (!m->host.id || !shenzhou(id)))
        m->host = m->view.list[0];
    if (m->host.vendor && (switching || shenzhou(id))) {
        m->phase = STABILIZING;
        m->stableSamples = 0;
        m->deadline = now + HOST_TIMEOUT_SEC;
        sampleHost(m, now);
        return;
    }
    startReady(m, now);
}
static void advanceSwitch(Mini *m, double now) {
    // Releasing the object and WindowServer taking it offline are asynchronous.
    // Only poll the list. Once the old screen is gone, recheck the host.
    if (!m->view.ok || now >= m->deadline) {
        failed(m, "无法确认旧屏已离线，已取消切换");
        return;
    }
    // An old mirror can linger after dropping our reference. Never build the
    // next display until the original host is alone, active and primary again.
    bool oldOnline = false, hostOnline = false;
    bool retiringPair = m->mirrored && m->host.vendor;
    for (unsigned i = 0; i < m->view.n; ++i) {
        Screen s = m->view.list[i];
        if (s.id == m->retiring && !oldOnline && (!s.mirror || retiringPair)) oldOnline = true;
        else if (m->host.vendor && !hostOnline && sameHost(s, m->host) &&
                 (retiringPair || hostCandidate(s))) hostOnline = true;
        else if (m->host.vendor || !placeholder(s)) {
            failed(m, "检测到其他屏幕或镜像，已取消切换");
            return;
        }
    }
    if (m->host.vendor && !hostOnline) {
        failed(m, "原主屏已离线，已取消切换");
        return;
    }
    if (oldOnline || (retiringPair && !canCreate(&m->view, m->host))) return;
    begin(m, m->profile, false, now);
}
static const char *liveNote(const Mini *m, bool verified) {
    if (m->mirrored) return "已保留同屏，原屏和虚拟屏显示同一桌面";
    if (!verified) return "已保留，刷新率未知";
    return m->host.vendor ? "已保留扩展屏，可在远程工具中选择 Mini32" : "本屏已核验";
}
static void keepScreen(Mini *m) {
    bool verified = exactRate(ownedScreen(m));
    m->phase = LIVE;
    // Automatic cable handoff is not consent to login restoration or to
    // silently keep the next manually selected virtual mode.
    m->confirmed[m->profile][m->mirrored] = verified && !m->takeover;
    m->note = m->takeover ? "HDMI 已断开，虚拟屏已接管" : liveNote(m, verified);
    m->takeover = false;
    if (verified && (m->automatic || m->resumeRestore)) save(m, true);
    m->resumeRestore = false;
}
static const char *modeProblem(const Mini *m, Screen own) {
    if (!m->view.ok) return "读取显示列表失败";
    if (!own.id) return "未找到新建的虚拟屏";
    if (!own.active) return "虚拟屏未激活";
    if (!m->host.vendor && (m->view.n != 1 || !own.main)) return "未形成唯一活动主屏";
    if (!own.w || !own.h || !own.pw || !own.ph) return "未读到虚拟屏的完整分辨率";
    if (!exactSize(own, m->profile)) {
        if (own.w == own.pw && own.h == own.ph) return "虚拟屏为 1 倍像素，未达到 2 倍 HiDPI";
        return "虚拟屏尺寸与目标 HiDPI 不符";
    }
    if (!own.hz) return "无法确认虚拟屏刷新率";
    return "虚拟屏刷新率未达到 60 Hz 要求";
}
// Read only. A mirror is eligible only when our active display is its
// source. Some snapshots omit the peer ID. In that case require exactly
// two mirror members and the original display to be the inactive member.
static bool systemPair(const Mini *m, Screen own, Screen host) {
    return m->host.vendor && m->host.id && m->view.ok && m->view.n == 2 &&
           own.id && host.id && sameHost(host, m->host) &&
           own.main && own.active && own.mirror && !own.mirrorOf &&
           host.mirror && !host.main &&
           (host.mirrorOf == own.id || (!host.mirrorOf && !host.active));
}
static const char *trialNote(const Mini *m, Screen own) {
    if (m->mirrored) return "系统已镜像，两边显示同一桌面。画面正常请点「保留同屏」";
    return own.hz ? "画面正常请点「保留当前虚拟屏」，超时自动释放" :
                    "刷新率未知，只能手动保留";
}
static void check(Mini *m, double now) {
    Snapshot *v = &m->view;
    Screen own = ownedScreen(m);
    Screen host = {0};
    bool hostOnline = false, ownOnline = false;
    const char *transition = NULL;
    bool pair = false;
    if (v->ok) {
        // Only the expected display IDs can take part in settling.
        // Foreign IDs, duplicate IDs and identity changes remain hard stops.
        for (unsigned i = 0; i < v->n; ++i) {
            Screen s = v->list[i];
            if (s.id == m->owned && !ownOnline) {
                ownOnline = true;
                if (s.mirror) transition = "虚拟屏处于镜像模式，已停止";
            } else if (m->host.vendor && s.id == m->host.id && !hostOnline) {
                hostOnline = true;
                host = s;
                if (!s.vendor && !s.model && !s.serial) {
                    transition = "无法读到原主屏标识，已停止";
                } else if (!sameHost(s, m->host)) {
                    failed(m, "原主屏设备标识改变，已停止");
                    return;
                } else if (s.mirror) transition = "原主屏处于镜像模式，已停止";
                else if (!s.active) transition = "原主屏未激活，已停止";
                else if (!s.main) transition = "原屏失去主屏地位，已停止";
            } else if (m->host.vendor || !placeholder(s)) {
                failed(m, "发现额外屏幕或编号变化，已停止");
                return;
            }
        }
        if (m->host.vendor && !hostOnline) transition = "原主屏已离线，已停止";
        else if (m->host.vendor && own.main && !transition)
            transition = "虚拟屏成为主屏，已停止";
        pair = systemPair(m, own, host);
        if (pair) transition = NULL;
        if (transition) {
            if (m->host.vendor && !m->automatic && now < m->settleUntil &&
                (m->phase == CHECKING || m->phase == TRIAL)) {
                // No configuration writes or retries while the host settles.
                m->note = "正在等待系统完成屏幕重排";
                if (m->problemSince < 0) m->problemSince = now;
                return;
            }
            failed(m, transition);
            return;
        }
    }
    bool topology = v->ok && (m->host.vendor ? (v->n == 2 && hostOnline && (pair || !own.main)) :
                                              (v->n == 1 && own.main));
    if (topology && pair != m->mirrored) {
        if (m->phase == LIVE || m->automatic) {
            failed(m, "显示方式与上次保留的不一致，已停止");
            return;
        }
        // While the user is reviewing a layout, changing it never extends
        // the confirmation deadline. An already queued click cannot accept it.
        m->mirrored = pair;
    }
    bool valid = topology && own.active && exactSize(own, m->profile) &&
                 (exactRate(own) || (own.hz == 0 && !m->automatic && !m->takeover && !pair));
    if (m->phase == CHECKING) {
        if (m->takeover && now >= m->deadline) {
            failed(m, valid ? "接管核验超时，已停止" : modeProblem(m, own));
            return;
        }
        m->problemSince = -1;
        m->note = m->host.vendor ? "正在核验 HiDPI 和显示方式，无需点击" : "等待唯一活动屏与目标模式";
        if (valid && (own.hz != 0 || now >= m->deadline)) {
            if (m->takeover || m->automatic || (m->confirmed[m->profile][m->mirrored] && exactRate(own))) {
                keepScreen(m);
            } else {
                m->phase = TRIAL;
                m->deadline = now + TRIAL_SEC;
                m->note = trialNote(m, own);
            }
        } else if (now >= m->deadline) {
            failed(m, modeProblem(m, own));
        }
        return;
    }
    if (m->phase == TRIAL && now >= m->deadline) {
        failed(m, m->mirrored ? "45 秒内未点「保留同屏」，已停止" :
               "45 秒内未点「保留当前虚拟屏」，已停止");
    } else if (!valid) {
        if (m->problemSince < 0) m->problemSince = now;
        m->note = "模式或在线状态异常，等待复核";
        if (now - m->problemSince >= CHECK_SEC)
            failed(m, modeProblem(m, own));
    } else {
        m->problemSince = -1;
        if (m->phase == LIVE) {
            m->note = liveNote(m, exactRate(own));
            if (!own.hz) {
                m->confirmed[m->profile][m->mirrored] = false;
                save(m, false);
            }
        } else m->note = trialNote(m, own);
    }
}
// A cable reconnect can receive a different CoreGraphics ID. The previous
// physical identity is only used for comparison, never to target a mode write.
static bool linkedHisense(Screen s, Screen previous) {
    if (!s.id || !s.hisense || !validHostIdentity(s)) return false;
    previous.id = 0;
    return !previous.vendor || sameHost(s, previous);
}
static bool unplugged(const Snapshot *v) {
    return allowed(*v) && (!v->n || !v->list[0].mirrorOf);
}
static bool sameSample(Screen s, Screen previous) {
    if (!s.id || !previous.id) return s.id == previous.id;
    return sameHost(s, previous) && s.modeID == previous.modeID && sameMode(s, previous);
}
// Only Shenzhou maps to physical TV sizes. For a tablet, retain its last
// confirmed profile for the next disconnect, never as a target for the TV.
static ProfileID tvProfile(Screen s, ProfileID previous) {
    if (!hostCandidate(s) || !s.hisense || s.mirrorOf) return PROFILE_COUNT;
    if (!shenzhou(previous))
        return s.w && s.h && s.pw && s.ph && s.hz > 0 ? previous : PROFILE_COUNT;
    if (useOriginal(s, PROFILE_SHENZHOU)) return PROFILE_SHENZHOU;
    if (useOriginal(s, PROFILE_SHENZHOU_900)) return PROFILE_SHENZHOU_900;
    return PROFILE_COUNT;
}
// Both directions share a fixed deadline even if the cable bounces. A timeout,
// conflict, or failed create returns to idle. No background recreate loop.
static void pollCable(Mini *m, double now) {
    const Snapshot *v = &m->view;
    if (!v->ok || now >= m->deadline) {
        failed(m, v->ok ? "HDMI 接管超时，请检查屏幕和 HiDPI 模式" : "无法读取屏幕，取消 HDMI 接管");
        return;
    }
    bool old = false;
    Screen tv = {0};
    for (unsigned i=0; i<v->n; ++i) {
        Screen s = v->list[i];
        if (m->retiring && s.id == m->retiring && !old && !s.hisense) old = true;
        else if (!tv.id && linkedHisense(s, m->linkedTV)) tv = s;
        else if (!(v->n == 1 && unplugged(v))) {
            failed(m, "出现其他屏幕或海信标识改变，取消 HDMI 接管");
            return;
        }
    }
    if (old) {
        m->stableSamples = 0;
        m->note = "等待旧虚拟屏离线，暂不接管";
        return;
    }
    m->retiring = 0;
    bool absent = unplugged(v);
    if (!absent && (!tv.id || v->n != 1)) {
        failed(m, "无法确认 HDMI 状态，已取消接管");
        return;
    }
    Phase next = absent ? UNPLUG_WAIT : REPLUG_WAIT;
    Screen current = v->n ? v->list[0] : (Screen){0};
    if (next != m->phase || !sameSample(current, m->sampleMode)) m->stableSamples = 0;
    m->phase = next;
    m->sampleMode = current;
    ProfileID id = tvProfile(tv, m->profile);
    if (!absent && id == PROFILE_COUNT) {
        m->stableSamples = 0;
        m->note = shenzhou(m->profile) ? "等待海信独自在线并恢复 2 倍 HiDPI、60 Hz" :
                                       "等待海信独自在线并恢复自己的分辨率";
        return;
    }
    m->note = absent ? "海信已离线，等待 3 秒后接管，可点停止" :
                       "海信已接回，正在核对主屏，可点停止";
    if (!sampledLongEnough(m, now)) return;
    // Verify one last time before either action. The real create backend has
    // its own extra online-list guard immediately before allocating a display.
    m->view = m->io.scan();
    v = &m->view;
    if (absent) {
        if (!unplugged(v) || !sameSample(v->n ? v->list[0] : (Screen){0}, current)) {
            failed(m, "建屏前 HDMI 状态改变，取消接管");
            return;
        }
        startReady(m, now);
        return;
    }
    if (!v->ok || v->n != 1 || !linkedHisense(v->list[0], m->linkedTV) ||
        !sameSample(v->list[0], current) || tvProfile(v->list[0], m->profile) != id) {
        failed(m, "接管前海信模式改变，未更改显示设置");
        return;
    }
    // Use the actual returning screen mode. Never replay a saved mode handle
    // or apply the virtual resolution to the TV on an automatic handoff.
    m->host = v->list[0];
    m->linkedTV = m->host;
    m->profile = id;
    m->phase = shenzhou(id) ? DIRECT : TV_ONLY;
    m->takeover = false;
    m->note = shenzhou(id) ? "海信已接管，直用电视当前 HiDPI 档位" :
                             "已释放虚拟屏，直用海信当前分辨率";
}
static void beginCable(Mini *m, Screen tv, bool returning, double now) {
    if (!save(m, false)) {
        failed(m, "无法关闭旧的虚拟屏恢复设置，取消接管");
        return;
    }
    // A saved CG mode belongs to the old connection. Discard it without
    // attempting to write the mode to the placeholder or reattached display.
    if (m->change.saved) {
        m->change.discard(m->change.saved);
        m->change = (ModeChange){0};
    }
    m->linkedTV = tv;
    m->host = (Screen){0};
    m->phase = returning ? REPLUG_WAIT : UNPLUG_WAIT;
    m->deadline = now + HOST_TIMEOUT_SEC;
    m->stableSamples = 0;
    m->sampleMode = (Screen){0};
    m->problemSince = -1;
    m->diagnostic[0] = 0;
    m->mirrored = m->automatic = m->resumeRestore = false;
    m->takeover = true;
    memset(m->confirmed, 0, sizeof m->confirmed);
    if (m->owned) {
        m->retiring = m->owned;
        m->owned = 0;
        m->io.drop();
        m->view = m->io.scan();
    }
    pollCable(m, now);
}
// The Huawei/iPad screen already exists. Accept only that same object as
// the sole, independent HiDPI main screen. Consume stale menu events here.
static void detachTV(Mini *m, double now) {
    Screen own = ownedScreen(m);
    if (m->phase != LIVE && now >= m->deadline) {
        failed(m, m->phase == TRIAL ? "45 秒内未确认，已停止" : "虚拟屏核验超时，已停止");
        return;
    }
    if (own.hisense || placeholder(own) || own.mirror || own.mirrorOf ||
        !own.active || !own.main || !exactSize(own, m->profile) || !exactRate(own)) {
        if (m->problemSince < 0) m->problemSince = now;
        if (now - m->problemSince < SETTLE_SEC)
            m->note = "海信已离线，正在复核当前虚拟屏";
        else failed(m, "拔线后未确认独立 HiDPI 主屏，已停止");
        return;
    }
    if (!save(m, false)) {
        failed(m, "无法清除原显示方式的启动恢复，已停止");
        return;
    }
    m->linkedTV = m->host;
    m->host = (Screen){0};
    m->mirrored = m->automatic = m->resumeRestore = false;
    m->settleUntil = 0;
    m->problemSince = -1;
    memset(m->confirmed, 0, sizeof m->confirmed);
    // Only the first successful verification starts a trial. Never renew it
    // when unplugging and never accept a click meant for the old layout.
    if (m->phase == CHECKING) {
        m->phase = TRIAL;
        m->deadline = now + TRIAL_SEC;
    }
    m->note = m->phase == TRIAL ? trialNote(m, own) : "海信已离线，继续使用当前虚拟屏";
}
static bool cableEvent(Mini *m, double now) {
    if (m->phase == UNPLUG_WAIT || m->phase == REPLUG_WAIT) {
        pollCable(m, now);
        return true;
    }
    if (!m->hotplug || !m->view.ok) return false;
    bool tablet = !shenzhou(m->profile);
    bool unconfirmed = m->phase == TRIAL ||
                       (m->phase == CHECKING && !m->automatic && !m->takeover);
    if (tablet && m->owned && m->host.hisense && (m->phase == LIVE || unconfirmed) &&
        m->view.n == 1 && m->view.list[0].id == m->owned) {
        detachTV(m, now);
        return true;
    }
    if ((m->phase == DIRECT || m->phase == TV_ONLY) && m->host.hisense &&
        (!m->change.saved || m->change.discard)) {
        if (unplugged(&m->view)) {
            beginCable(m, m->host, false, now);
            return true;
        }
        // A quick physical replug can complete between two timer ticks.
        if (m->view.n == 1 && m->view.list[0].id != m->host.id &&
            linkedHisense(m->view.list[0], m->host)) {
            beginCable(m, m->host, true, now);
            return true;
        }
    }
    if (m->host.vendor || !m->owned ||
        !(m->phase == LIVE || (m->phase == CHECKING && m->takeover) ||
          (tablet && unconfirmed))) return false;
    // Release only our own object, including when the system temporarily
    // mirrored it or changed ordering. Other displays use the normal guard.
    Screen tv = {0};
    bool owned = false;
    for (unsigned i=0; i<m->view.n; ++i) {
        Screen s = m->view.list[i];
        if (s.id == m->owned && !owned && !s.hisense) owned = true;
        else if (!tv.id && linkedHisense(s, m->linkedTV)) tv = s;
        else return false;
    }
    if (!tv.id) return false;
    if (unconfirmed) {
        reset(m, "海信已接回，已释放未确认的虚拟屏", true);
        return true;
    }
    beginCable(m, tv, true, now);
    return true;
}
bool canSelect(const Mini *m, ProfileID id) {
    if ((unsigned)id >= PROFILE_COUNT) return false;
    if (m->phase == IDLE) return canCreate(&m->view, m->host);
    if (m->phase == TV_ONLY) return targetReady(m);
    if (m->phase == DIRECT || m->phase == MODE_TRIAL) return m->profile != id && targetReady(m);
    return (m->phase == LIVE || m->phase == TRIAL) &&
           m->problemSince < 0 && m->profile != id;
}
void selectProfile(Mini *m, ProfileID id, double now) {
    if ((unsigned)id >= PROFILE_COUNT) return;
    if (m->phase == DIRECT || m->phase == TV_ONLY || m->phase == MODE_TRIAL) {
        Phase old = m->phase;
        act(m, TICK, now);
        if (m->phase != old || !canSelect(m, id)) return;
        if (m->change.saved) {
            const char *error = undoMode(m, false);
            if (error) { failed(m, error); return; }
            // Keep the pre-change reference for the recovery and stability checks.
            m->phase = SWITCHING;
            begin(m, id, false, now);
            return;
        }
        m->phase = IDLE;
    }
    if (m->phase == IDLE) {
        m->linkedTV = (Screen){0};
        begin(m, id, false, now);
        return;
    }
    // A stale click must still process hot-plug and expiry, but must not
    // become a new selection if the previous operation just finished.
    bool selectable = canSelect(m, id);
    uint32_t previousHost = m->host.id;
    act(m, TICK, now);
    if (!selectable || !m->owned || previousHost != m->host.id || !canSelect(m, id)) return;
    bool resume = m->restore || m->resumeRestore;
    if (!save(m, false)) return;
    m->diagnostic[0] = 0;
    m->resumeRestore = resume;
    m->automatic = false;
    m->retiring = m->owned;
    m->owned = 0;
    m->profile = id;
    m->phase = SWITCHING;
    m->deadline = now + CHECK_SEC;
    m->note = "等待旧屏离线，可点「停止」取消切换";
    m->io.drop();
    m->view = m->io.scan();
    advanceSwitch(m, now);
}
void act(Mini *m, Event e, double now) {
    if (e == QUIT || e == STOP) {
        reset(m, "已停止，检查下方在线列表", e == STOP);
        return;
    }
    m->view = m->io.scan();
    if (e == HOTPLUG) {
        bool enable = !m->hotplug;
        if (!m->io.saveHotplug || !m->io.saveHotplug(enable)) {
            m->note = "无法保存 HDMI 自动接管选项，请检查设置";
            return;
        }
        m->hotplug = enable;
        if (!enable && m->takeover) reset(m, "已取消本次接管并关闭自动接管", true);
        if (!enable && m->phase == TV_ONLY) reset(m, "已关闭自动接管，保留海信当前分辨率", false);
        if (!enable) m->linkedTV = (Screen){0};
        // Changing a preference alone must never start a display operation.
        return;
    }
    if (e == OPEN && m->phase == IDLE) {
        m->problemSince = -1;
        m->note = "待机，尚未创建";
        if (m->restore) {
            m->phase = COUNTDOWN;
            m->deadline = now + LOGIN_SEC;
            m->note = "可点「停止」取消本次及后续恢复";
        }
        return;
    }
    if (cableEvent(m, now)) return;
    if (m->phase == DIRECT || m->phase == TV_ONLY || m->phase == MODE_CHECK || m->phase == MODE_TRIAL) {
        if (!targetReady(m)) {
            failed(m, "直用主屏状态改变，已停止，不自动建屏");
        } else if (m->phase == MODE_CHECK) {
            if (now >= m->deadline) failed(m, "主屏核验超时，取消试用");
            else if (e == TICK) {
                m->phase = MODE_TRIAL;
                m->deadline = now + TRIAL_SEC;
                m->note = "电视和远程均正常再点「保留主屏分辨率」，超时恢复原模式";
            }
        } else if (m->phase == MODE_TRIAL) {
            if (now >= m->deadline) failed(m, "45 秒内未确认，已结束主屏试用");
            else if (e == KEEP) {
                m->phase = DIRECT;
                m->note = "已保留本次主屏分辨率，停止、换档或退出时恢复";
            }
        }
        return;
    }
    if (m->phase == STABILIZING) {
        if (e == TICK) sampleHost(m, now);
        return;
    }
    if (m->phase == COUNTDOWN) {
        if (e == TICK && now >= m->deadline) begin(m, m->profile, true, now);
        return;
    }
    if (m->phase == SWITCHING) {
        advanceSwitch(m, now);
        return;
    }
    if (m->phase == IDLE) {
        if (e == COEXIST && canToggleCoexist(m)) {
            m->host = m->host.vendor ? (Screen){0} : m->view.list[0];
            m->note = !m->host.vendor ? "无头保护已开启" : m->host.hisense ?
                      "海信已识别，神舟大字可临时切换分辨率，需确认" :
                      "请选择档位，神舟尺寸匹配时直接使用原主屏";
        } else if (e == TOGGLE && m->restore) save(m, false);
        return;
    }
    bool offered = m->phase == TRIAL && m->problemSince < 0;
    bool previousPair = m->mirrored;
    check(m, now);
    if (m->problemSince >= 0 || m->phase == IDLE) return;
    if (e == KEEP && offered && previousPair == m->mirrored && m->phase == TRIAL) {
        keepScreen(m);
    } else if (e == TOGGLE && canToggleRestore(m)) save(m, !m->restore);
}
