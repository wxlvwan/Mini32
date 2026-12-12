#include "mini.h"
#include <stdio.h>

bool placeholder(Screen s) {
    // A heuristic, never a general test for virtual displays.
    return s.id && s.vendor == 0x756e6b6e && s.model == 0x76697274 &&
           s.serial == 0 && !s.mirror;
}
bool allowed(Snapshot s) {
    return s.ok && (!s.n || (s.n == 1 && placeholder(s.list[0])));
}
bool exactSize(Screen s) {
    return s.w == W && s.h == H && s.pw == PW && s.ph == PH;
}
bool exactRate(Screen s) { return s.hz >= HZ - 0.1 && s.hz <= HZ + 0.1; }
const char *phaseName(Phase p) {
    static const char *names[] = {"待机", "即将恢复", "核验中", "待确认", "保持中"};
    return names[p];
}
void formatScreen(Screen s, char *out, size_t len) {
    char rate[48] = "刷新率未知";
    if (s.hz > 0) snprintf(rate, sizeof rate, "%.2f Hz", s.hz);
    snprintf(out, len, "#%u%s%s%s  %zu×%zu  /  %zu×%zu px  %s%s",
        s.id, s.main ? " 主屏" : "", s.active ? "" : " 非活动",
        s.mirror ? " 镜像" : "", s.w, s.h, s.pw, s.ph, rate,
        placeholder(s) ? "  疑似占位" : "");
}
static bool save(Mini *m, bool flag) {
    if (m->restore == flag) return true;
    if (!m->io.save(flag)) {
        m->note = "无法更改恢复设置，请检查登录项和文件权限";
        return false;
    }
    m->restore = flag;
    return true;
}
static void reset(Mini *m, const char *why, bool forget) {
    if (m->owned) m->io.drop();
    m->owned = 0;
    m->phase = IDLE;
    m->automatic = false;
    m->problemSince = -1;
    m->note = why;
    if (forget) save(m, false);
    m->view = m->io.scan();
}
static void begin(Mini *m, bool automatic, double now) {
    // Disarm on disk BEFORE entering the private API, even on automatic launch.
    if (!save(m, false)) { m->phase = IDLE; return; }
    m->view = m->io.scan();
    if (!allowed(m->view)) {
        reset(m, "屏幕在线或状态不明，未创建", false);
        return;
    }
    m->owned = m->io.create();
    if (!m->owned) {
        m->io.drop();
        reset(m, "创建失败，已请求清理。请检查系统兼容性", false);
        return;
    }
    m->automatic = automatic;
    m->phase = CHECKING;
    m->note = "等待唯一活动屏与目标模式";
    m->deadline = now + CHECK_SEC;
    m->problemSince = -1;
    m->view = m->io.scan();
}
static void check(Mini *m, double now) {
    Snapshot *v = &m->view;
    Screen own = {0};
    if (v->ok) {
        for (unsigned i = 0; i < v->n; ++i) {
            Screen s = v->list[i];
            if (s.mirror || (s.id != m->owned && !placeholder(s))) {
                reset(m, "检测到其他屏幕或镜像，已请求释放本屏", true);
                return;
            }
            if (s.id == m->owned) own = s;
        }
    }
    bool sole = v->ok && v->n == 1 && own.active && own.main;
    bool valid = sole && exactSize(own) &&
                 (exactRate(own) || (own.hz == 0 && !m->automatic));
    if (m->phase == CHECKING) {
        if (valid && (own.hz != 0 || now >= m->deadline)) {
            if (m->automatic) {
                m->phase = LIVE;
                m->note = "已按启动偏好恢复";
                save(m, true);
            } else {
                m->phase = TRIAL;
                m->deadline = now + TRIAL_SEC;
                m->note = own.hz ? "画面正常请点「保留」，超时自动释放" :
                                   "刷新率未知，只能手动保留";
            }
        } else if (now >= m->deadline) {
            reset(m, "未核实唯一活动屏及目标模式，已请求释放", true);
        }
        return;
    }
    if (m->phase == TRIAL && now >= m->deadline) {
        reset(m, "未及时确认，已请求释放", true);
    } else if (!valid) {
        if (m->problemSince < 0) m->problemSince = now;
        m->note = "模式或在线状态异常，等待复核";
        if (now - m->problemSince >= CHECK_SEC)
            reset(m, "复核失败，已请求释放。请检查后手动重建", true);
    } else {
        m->problemSince = -1;
        if (m->phase == LIVE) {
            m->note = own.hz ? "本屏已核验" : "已保留，刷新率未知";
            if (!own.hz) save(m, false);
        } else m->note = own.hz ? "画面正常请点「保留」，超时自动释放" :
                                   "刷新率未知，只能手动保留";
    }
}
void act(Mini *m, Event e, double now) {
    if (e == QUIT || e == STOP) {
        reset(m, "已停止，检查下方在线列表", e == STOP);
        return;
    }
    m->view = m->io.scan();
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
    if (m->phase == COUNTDOWN) {
        if (e == TICK && now >= m->deadline) begin(m, true, now);
        return;
    }
    if (m->phase == IDLE) {
        if (e == START) begin(m, false, now);
        else if (e == TOGGLE && m->restore) save(m, false);
        return;
    }
    check(m, now);
    if (m->problemSince >= 0 || m->phase == IDLE) return;
    if (e == KEEP && m->phase == TRIAL) {
        m->phase = LIVE;
        m->note = exactRate(m->view.list[0]) ? "本屏已核验" : "已保留，刷新率未知";
    } else if (e == TOGGLE && m->phase == LIVE &&
               (m->restore || exactRate(m->view.list[0]))) save(m, !m->restore);
}
