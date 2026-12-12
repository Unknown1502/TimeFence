/* Governor core. See include/timefence/governor.h for the contract and the (non-)claims. */
#include "timefence/governor.h"

#include <stdio.h>
#include <string.h>

#include "timefence/budget.h"

/* ---- events -------------------------------------------------------------------------------- */

const char *tf_ev_name(tf_ev_kind_t k)
{
    switch (k) {
    case TF_EV_CREATE:
        return "CREATE";
    case TF_EV_MODIFY:
        return "MODIFY";
    case TF_EV_REMOVE:
        return "REMOVE";
    case TF_EV_JOIN:
        return "JOIN";
    case TF_EV_EXIT:
        return "EXIT";
    case TF_EV_PULSE:
        return "PULSE";
    case TF_EV_ENFORCE:
        return "ENFORCE";
    case TF_EV_RESTORE:
        return "RESTORE";
    case TF_EV_WINDOW:
        return "WINDOW";
    case TF_EV_LEAK:
        return "LEAK";
    case TF_EV_ERROR:
        return "ERROR";
    case TF_EV_NONE:
        break;
    }
    return "NONE";
}

static tf_ns_t now_of(tf_gov_t *g)
{
    tf_ns_t t = 0;
    if (g->plat.now_ns(g->plat.ctx, &t) != 0) {
        g->platform_errors++;
        return 0;
    }
    return t;
}

static tf_event_t *emit(tf_gov_t *g, tf_ev_kind_t kind, int part, int32_t pid, int32_t err, uint64_t a, uint64_t b,
                        uint64_t c)
{
    uint64_t seq = ++g->next_seq;
    tf_event_t *e = &g->ring[(seq - 1) % TF_EV_RING];
    memset(e, 0, sizeof *e);
    e->seq = seq;
    e->ts_ns = now_of(g);
    e->kind = kind;
    e->pid = pid;
    e->err = err;
    e->a = a;
    e->b = b;
    e->c = c;
    const tf_partition_t *p = part >= 0 ? tf_acct_get(&g->acct, part) : NULL;
    if (p != NULL) {
        memcpy(e->part, p->name, sizeof e->part);
    }
    return e;
}

size_t tf_event_format(const tf_event_t *ev, char *buf, size_t len)
{
    if (len == 0) {
        return 0;
    }
    int n = snprintf(buf, len, "seq=%llu t=%llu ev=%s part=%s pid=%d err=%d a=%llu b=%llu c=%llu d=%llu\n",
                     (unsigned long long)ev->seq, (unsigned long long)ev->ts_ns, tf_ev_name(ev->kind),
                     ev->part[0] != '\0' ? ev->part : "-", (int)ev->pid, (int)ev->err, (unsigned long long)ev->a,
                     (unsigned long long)ev->b, (unsigned long long)ev->c, (unsigned long long)ev->d);
    if (n < 0 || (size_t)n >= len) {
        buf[0] = '\0';
        return 0;
    }
    return (size_t)n;
}

size_t tf_gov_events_since(const tf_gov_t *g, uint64_t since, char *buf, size_t len, uint64_t *next_since,
                           uint64_t *lost)
{
    uint64_t newest = g->next_seq;
    uint64_t oldest = newest > TF_EV_RING ? newest - TF_EV_RING + 1 : 1;
    uint64_t first = since + 1;
    uint64_t skipped = 0;
    if (first < oldest) {
        skipped = oldest - first;
        first = oldest;
    }
    if (lost != NULL) {
        *lost = skipped;
    }
    size_t used = 0;
    uint64_t seq = first;
    if (len > 0) {
        buf[0] = '\0';
    }
    for (; seq <= newest && len > 0; seq++) {
        char line[256];
        size_t n = tf_event_format(&g->ring[(seq - 1) % TF_EV_RING], line, sizeof line);
        if (n == 0 || used + n >= len) {
            break;
        }
        memcpy(buf + used, line, n);
        used += n;
        buf[used] = '\0';
    }
    if (next_since != NULL) {
        *next_since = seq - 1 < since ? since : seq - 1;
    }
    return used;
}

/* ---- helpers ------------------------------------------------------------------------------- */

static tf_gmember_t *gm_find(tf_gpart_t *gp, int32_t pid)
{
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        if (gp->members[i].in_use && gp->members[i].pid == pid) {
            return &gp->members[i];
        }
    }
    return NULL;
}

static tf_gmember_t *gm_alloc(tf_gpart_t *gp, int32_t pid)
{
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        if (!gp->members[i].in_use) {
            memset(&gp->members[i], 0, sizeof gp->members[i]);
            gp->members[i].in_use = true;
            gp->members[i].pid = pid;
            return &gp->members[i];
        }
    }
    return NULL;
}

static void err_event(tf_gov_t *g, int part, int32_t pid, int op, int err)
{
    g->platform_errors++;
    emit(g, TF_EV_ERROR, part, pid, err, (uint64_t)op, 0, 0);
}

/* Operation codes for TF_EV_ERROR.a */
enum { OP_READ_CPU = 1, OP_LIST = 2, OP_GET = 3, OP_SET = 4, OP_ARM = 5, OP_STOP = 6, OP_CONT = 7 };

/* Demote every thread of a member that is not yet tracked. Returns threads demoted; *fail gets failures.
 * `leak_pass`: report each found thread as a LEAK event (new thread, or one that raised its priority). */
static uint32_t demote_member(tf_gov_t *g, int part, tf_gmember_t *m, uint32_t *fail, bool leak_pass)
{
    int32_t tids[TF_SCAN_TIDS];
    int n = 0;
    uint32_t done = 0;
    int rc = g->plat.list_tids(g->plat.ctx, m->pid, tids, TF_SCAN_TIDS, &n);
    if (rc != 0) {
        err_event(g, part, m->pid, OP_LIST, rc);
        (*fail)++;
        return 0;
    }
    for (int i = 0; i < n; i++) {
        tf_saved_t *s = NULL;
        for (uint32_t k = 0; k < m->nsaved; k++) {
            if (m->saved[k].tid == tids[i]) {
                s = &m->saved[k];
                break;
            }
        }
        int policy = 0, prio = 0;
        rc = g->plat.get_sched(g->plat.ctx, m->pid, tids[i], &policy, &prio);
        if (rc != 0) {
            err_event(g, part, m->pid, OP_GET, rc);
            (*fail)++;
            continue;
        }
        if (s != NULL) {
            if (prio <= TF_LOW_PRIO) {
                continue; /* still demoted */
            }
            /* The thread raised its own priority after demotion: keep the ORIGINAL saved value, demote again. */
            rc = g->plat.set_sched(g->plat.ctx, m->pid, tids[i], s->policy, TF_LOW_PRIO);
            if (rc != 0) {
                err_event(g, part, m->pid, OP_SET, rc);
                (*fail)++;
            } else {
                done++;
                g->leaks++;
                emit(g, TF_EV_LEAK, part, m->pid, 0, (uint64_t)tids[i], 1, 0);
            }
            continue;
        }
        if (m->nsaved >= TF_MAX_SAVED_TIDS) {
            m->truncated++;
            (*fail)++;
            continue;
        }
        tf_saved_t *ns = &m->saved[m->nsaved];
        ns->tid = tids[i];
        ns->policy = policy;
        ns->prio = prio;
        m->nsaved++;
        if (prio > TF_LOW_PRIO) {
            rc = g->plat.set_sched(g->plat.ctx, m->pid, tids[i], policy, TF_LOW_PRIO);
            if (rc != 0) {
                err_event(g, part, m->pid, OP_SET, rc);
                (*fail)++;
                m->nsaved--; /* not demoted: nothing to restore */
                continue;
            }
        }
        done++;
        if (leak_pass) {
            g->leaks++;
            emit(g, TF_EV_LEAK, part, m->pid, 0, (uint64_t)tids[i], 0, 0);
        }
    }
    return done;
}

static void enforce_part(tf_gov_t *g, int part)
{
    tf_gpart_t *gp = &g->parts[part];
    const tf_partition_t *p = tf_acct_get(&g->acct, part);
    uint32_t done = 0, fail = 0;
    bool newly = !gp->enforced;
    if (newly) {
        gp->enforced = true;
        gp->enforced_mode = gp->mode;
        g->enforcements++;
    }
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        tf_gmember_t *m = &gp->members[i];
        if (!m->in_use || m->enforced) {
            continue;
        }
        (void)g->plat.arm_cpu(g->plat.ctx, m->pid, 0);
        m->cpu_timer_armed = false;
        m->cpu_deadline_ns = 0;
        if (gp->enforced_mode == TF_MODE_HARD) {
            int rc = g->plat.stop_proc(g->plat.ctx, m->pid);
            if (rc != 0) {
                err_event(g, part, m->pid, OP_STOP, rc);
                fail++;
                continue;
            }
            done++;
        } else {
            done += demote_member(g, part, m, &fail, false);
        }
        m->enforced = true;
    }
    if (newly || done > 0 || fail > 0) {
        emit(g, TF_EV_ENFORCE, part, 0, 0, done, fail, tf_acct_consumed(p));
    }
    if (gp->enforced_mode == TF_MODE_ADAPTIVE) {
        tf_ns_t now = now_of(g);
        tf_ns_t leak = p->window_ns / 4 > TF_LEAK_MIN_NS ? p->window_ns / 4 : TF_LEAK_MIN_NS;
        if (g->next_leak_ns == 0 || now + leak < g->next_leak_ns) {
            g->next_leak_ns = now + leak;
        }
    }
}

static uint32_t restore_member(tf_gov_t *g, int part, tf_gmember_t *m, tf_mode_t mode, uint32_t *fail)
{
    uint32_t done = 0;
    if (mode == TF_MODE_HARD) {
        int rc = g->plat.cont_proc(g->plat.ctx, m->pid);
        if (rc != 0) {
            err_event(g, part, m->pid, OP_CONT, rc);
            (*fail)++;
        } else {
            done++;
        }
    } else {
        for (uint32_t k = 0; k < m->nsaved; k++) {
            int rc = g->plat.set_sched(g->plat.ctx, m->pid, m->saved[k].tid, m->saved[k].policy, m->saved[k].prio);
            if (rc != 0) {
                err_event(g, part, m->pid, OP_SET, rc);
                (*fail)++;
            } else {
                done++;
            }
        }
    }
    m->nsaved = 0;
    m->truncated = 0;
    m->enforced = false;
    return done;
}

static uint32_t restore_part(tf_gov_t *g, int part)
{
    tf_gpart_t *gp = &g->parts[part];
    uint32_t done = 0, fail = 0;
    bool any = false;
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        tf_gmember_t *m = &gp->members[i];
        if (m->in_use && m->enforced) {
            any = true;
            done += restore_member(g, part, m, gp->enforced_mode, &fail);
        }
    }
    if (any || gp->enforced) {
        emit(g, TF_EV_RESTORE, part, 0, 0, done, fail, 0);
        g->restores++;
    }
    gp->enforced = false;
    return fail;
}

/* Read every member's CPU clock into the accounting engine; a failed read means the process is gone. */
static void observe_all(tf_gov_t *g, int part)
{
    tf_gpart_t *gp = &g->parts[part];
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        tf_gmember_t *m = &gp->members[i];
        if (!m->in_use) {
            continue;
        }
        tf_ns_t cpu = 0;
        int rc = g->plat.read_cpu(g->plat.ctx, m->pid, &cpu);
        if (rc != 0) {
            (void)tf_acct_exited(&g->acct, m->pid);
            (void)g->plat.release(g->plat.ctx, m->pid);
            emit(g, TF_EV_EXIT, part, m->pid, rc, 0, 0, 0);
            m->in_use = false;
            m->cpu_timer_armed = false;
            m->cpu_deadline_ns = 0;
            continue;
        }
        m->cpu_now_ns = cpu;
        (void)tf_acct_observe(&g->acct, m->pid, cpu);
    }
}

static uint32_t count_members(const tf_gpart_t *gp)
{
    uint32_t n = 0;
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        n += gp->members[i].in_use ? 1u : 0u;
    }
    return n;
}

static void arm_cpu_deadline(tf_gov_t *g, int part, tf_gmember_t *m, tf_ns_t share)
{
    tf_ns_t desired = m->cpu_now_ns > UINT64_MAX - share ? UINT64_MAX : m->cpu_now_ns + share;
    if (m->cpu_timer_armed) {
        bool expired = false;
        int rc = g->plat.cpu_timer_expired(g->plat.ctx, m->pid, &expired);
        if (rc != 0) {
            err_event(g, part, m->pid, OP_ARM, rc);
            return;
        }
        if (expired || desired >= m->cpu_deadline_ns) {
            return;
        }
    }

    int rc = g->plat.arm_cpu_abs(g->plat.ctx, m->pid, desired);
    if (rc != 0) {
        err_event(g, part, m->pid, OP_ARM, rc);
        return;
    }
    m->cpu_deadline_ns = desired;
    m->cpu_timer_armed = true;
}

/* Single decision point: observe, then enforce, extend enforcement to new members, or (re)arm the timers. */
static void evaluate(tf_gov_t *g, int part)
{
    tf_gpart_t *gp = &g->parts[part];
    const tf_partition_t *p = tf_acct_get(&g->acct, part);
    observe_all(g, part);
    uint32_t nm = count_members(gp);
    if (nm == 0) {
        gp->enforced = false; /* nobody left to restore; the next activation starts clean */
        return;
    }
    tf_ns_t remaining = tf_acct_remaining(p);
    if (gp->enforced || tf_budget_should_enforce(remaining, g->tick_ns)) {
        enforce_part(g, part);
        return;
    }
    tf_ns_t share = 0;
    if (tf_budget_arm_share(remaining, nm, g->tick_ns, &share) != TF_OK) {
        return;
    }
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        tf_gmember_t *m = &gp->members[i];
        if (m->in_use) {
            arm_cpu_deadline(g, part, m, share);
        }
    }
}

static void roll_part(tf_gov_t *g, int part, tf_ns_t now)
{
    observe_all(g, part);
    tf_window_summary_t s;
    if (tf_acct_window_roll(&g->acct, part, now, &s) != TF_OK) {
        return;
    }
    tf_event_t *window_event = emit(g, TF_EV_WINDOW, part, 0, 0, s.consumed_ns, s.budget_ns,
                                    (s.incomplete ? 1u : 0u) | (s.overshoot_ns > 0 ? 2u : 0u));
    window_event->d = s.overshoot_ns;
    /* evaluate() sees carried debt in tf_acct_remaining() before any fresh timer is armed. */
    const tf_partition_t *p = tf_acct_get(&g->acct, part);
    if (!tf_budget_should_enforce(tf_acct_remaining(p), g->tick_ns)) {
        (void)restore_part(g, part);
    }
    evaluate(g, part);
}

/* ---- public API ---------------------------------------------------------------------------- */

tf_status_t tf_gov_init(tf_gov_t *g, const tf_platform_t *plat, uint32_t ncpu, tf_ns_t tick_ns, int32_t self_pid)
{
    if (g == NULL || plat == NULL || plat->now_ns == NULL || plat->read_cpu == NULL || plat->list_tids == NULL ||
        plat->get_sched == NULL || plat->set_sched == NULL || plat->arm_cpu == NULL || plat->release == NULL ||
        plat->stop_proc == NULL || plat->cont_proc == NULL || plat->arm_cpu_abs == NULL ||
        plat->cpu_timer_expired == NULL || tick_ns == 0 || tick_ns > TF_NS_PER_S) {
        return TF_EINVAL;
    }
    memset(g, 0, sizeof *g);
    g->plat = *plat;
    g->tick_ns = tick_ns;
    g->self_pid = self_pid;
    return tf_acct_init(&g->acct, ncpu, tick_ns * 5);
}

static void reply_text(char *reply, size_t len, const char *head, const char *tail)
{
    if (len > 0 && snprintf(reply, len, "%s %s", head, tail) < 0) {
        reply[0] = '\0';
    }
}

static tf_status_t fail_reply(char *reply, size_t len, tf_status_t st, const char *why)
{
    if (len > 0) {
        char head[80];
        (void)snprintf(head, sizeof head, "ERR %s:", tf_status_str(st));
        reply_text(reply, len, head, why);
    }
    return st;
}

static void remove_part_members(tf_gov_t *g, int part)
{
    tf_gpart_t *gp = &g->parts[part];
    (void)restore_part(g, part);
    for (int i = 0; i < TF_MAX_MEMBERS; i++) {
        tf_gmember_t *m = &gp->members[i];
        if (!m->in_use) {
            continue;
        }
        tf_ns_t cpu = 0;
        if (g->plat.read_cpu(g->plat.ctx, m->pid, &cpu) == 0) {
            (void)tf_acct_leave(&g->acct, m->pid, cpu);
        } else {
            (void)tf_acct_exited(&g->acct, m->pid);
        }
        (void)g->plat.release(g->plat.ctx, m->pid);
        m->in_use = false;
    }
}

tf_status_t tf_gov_command(tf_gov_t *g, const char *buf, size_t len, char *reply, size_t reply_len)
{
    tf_cmd_t c;
    char why[96];
    if (reply_len > 0) {
        reply[0] = '\0';
    }
    tf_status_t st = tf_cmd_parse_buf(buf, len, &c, why, sizeof why);
    if (st != TF_OK) {
        return fail_reply(reply, reply_len, st, why);
    }
    int part = -1;
    switch (c.kind) {
    case TF_CMD_CREATE: {
        if (!c.has_budget || !c.has_window) {
            return fail_reply(reply, reply_len, TF_EINVAL, "create needs budget= and window=");
        }
        st = tf_acct_create(&g->acct, c.name, c.budget_bp, c.window_ns, now_of(g), &part);
        if (st != TF_OK) {
            return fail_reply(reply, reply_len, st, c.name);
        }
        memset(&g->parts[part], 0, sizeof g->parts[part]);
        g->parts[part].mode = c.has_mode ? c.mode : TF_MODE_ADAPTIVE;
        emit(g, TF_EV_CREATE, part, 0, 0, c.budget_bp, c.window_ns, 0);
        reply_text(reply, reply_len, "OK created", c.name);
        return TF_OK;
    }
    case TF_CMD_MODIFY: {
        st = tf_acct_find(&g->acct, c.name, &part);
        if (st != TF_OK) {
            return fail_reply(reply, reply_len, st, c.name);
        }
        const tf_partition_t *p = tf_acct_get(&g->acct, part);
        uint32_t bp = c.has_budget ? c.budget_bp : p->budget_bp;
        tf_ns_t win = c.has_window ? c.window_ns : p->window_ns;
        if (c.has_budget || c.has_window) {
            st = tf_acct_modify(&g->acct, part, bp, win);
            if (st != TF_OK) {
                return fail_reply(reply, reply_len, st, c.name);
            }
        }
        if (c.has_mode) {
            g->parts[part].mode = c.mode; /* the active enforcement (if any) keeps its own mode until restore */
        }
        emit(g, TF_EV_MODIFY, part, 0, 0, bp, win, 0);
        reply_text(reply, reply_len, "OK modified", c.name);
        return TF_OK;
    }
    case TF_CMD_REMOVE: {
        st = tf_acct_find(&g->acct, c.name, &part);
        if (st != TF_OK) {
            return fail_reply(reply, reply_len, st, c.name);
        }
        remove_part_members(g, part);
        emit(g, TF_EV_REMOVE, part, 0, 0, 0, 0, 0);
        st = tf_acct_remove(&g->acct, part);
        if (st != TF_OK) {
            return fail_reply(reply, reply_len, st, c.name);
        }
        memset(&g->parts[part], 0, sizeof g->parts[part]);
        reply_text(reply, reply_len, "OK removed", c.name);
        return TF_OK;
    }
    case TF_CMD_JOIN: {
        st = tf_acct_find(&g->acct, c.name, &part);
        if (st != TF_OK) {
            return fail_reply(reply, reply_len, st, c.name);
        }
        if (!c.has_pid || c.pid < 2 || c.pid == g->self_pid) {
            return fail_reply(reply, reply_len, TF_EINVAL, "pid must be a user process (not 0/1 and not the governor)");
        }
        tf_ns_t cpu = 0;
        int rc = g->plat.read_cpu(g->plat.ctx, c.pid, &cpu);
        if (rc != 0) {
            return fail_reply(reply, reply_len, TF_ENOENT, "no such process or CPU clock unreadable");
        }
        tf_gmember_t *m = gm_alloc(&g->parts[part], c.pid);
        if (m == NULL) {
            return fail_reply(reply, reply_len, TF_ENOSPC, "member table full");
        }
        bool was_idle = tf_acct_get(&g->acct, part)->nmembers == 0;
        st = tf_acct_join(&g->acct, part, c.pid, cpu);
        if (st != TF_OK) {
            m->in_use = false;
            return fail_reply(reply, reply_len, st, "join refused (already in a partition?)");
        }
        if (was_idle) {
            (void)tf_acct_restart_window(&g->acct, part, now_of(g)); /* first window of an activation is a full one */
        }
        emit(g, TF_EV_JOIN, part, c.pid, 0, 0, 0, 0);
        evaluate(g, part);
        reply_text(reply, reply_len, "OK joined", c.name);
        return TF_OK;
    }
    case TF_CMD_NONE:
        break;
    }
    return fail_reply(reply, reply_len, TF_EINVAL, "unknown command");
}

tf_status_t tf_gov_on_budget(tf_gov_t *g, int32_t pid)
{
    int part = -1;
    if (tf_acct_part_of(&g->acct, pid, &part) != TF_OK) {
        return TF_ENOENT; /* stale pulse for a process that left */
    }
    tf_gmember_t *m = gm_find(&g->parts[part], pid);
    if (m != NULL) {
        m->cpu_timer_armed = false;
        m->cpu_deadline_ns = 0;
    }
    g->pulses++;
    observe_all(g, part);
    const tf_partition_t *p = tf_acct_get(&g->acct, part);
    emit(g, TF_EV_PULSE, part, pid, 0, tf_acct_consumed(p), p->budget_ns, 0);
    evaluate(g, part);
    return TF_OK;
}

tf_status_t tf_gov_on_exit(tf_gov_t *g, int32_t pid)
{
    int part = -1;
    if (tf_acct_part_of(&g->acct, pid, &part) != TF_OK) {
        return TF_ENOENT;
    }
    tf_gmember_t *m = gm_find(&g->parts[part], pid);
    (void)tf_acct_exited(&g->acct, pid);
    (void)g->plat.release(g->plat.ctx, pid);
    emit(g, TF_EV_EXIT, part, pid, 0, 0, 0, 0);
    if (m != NULL) {
        m->in_use = false;
    }
    evaluate(g, part);
    return TF_OK;
}

tf_status_t tf_gov_on_timer(tf_gov_t *g)
{
    tf_ns_t now = now_of(g);
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        const tf_partition_t *p = tf_acct_get(&g->acct, i);
        if (p != NULL && p->in_use && p->nmembers > 0 && p->window_start_ns + p->window_ns <= now) {
            roll_part(g, i, now); /* idle partitions (no members) are never rolled: no wake-ups, no event spam */
        }
    }
    if (g->next_leak_ns != 0 && g->next_leak_ns <= now) {
        bool again = false;
        tf_ns_t soonest = 0;
        for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
            const tf_partition_t *p = tf_acct_get(&g->acct, i);
            tf_gpart_t *gp = &g->parts[i];
            if (p == NULL || !p->in_use || !gp->enforced || gp->enforced_mode != TF_MODE_ADAPTIVE) {
                continue;
            }
            uint32_t fail = 0;
            for (int k = 0; k < TF_MAX_MEMBERS; k++) {
                if (gp->members[k].in_use && gp->members[k].enforced) {
                    (void)demote_member(g, i, &gp->members[k], &fail, true);
                }
            }
            tf_ns_t leak = p->window_ns / 4 > TF_LEAK_MIN_NS ? p->window_ns / 4 : TF_LEAK_MIN_NS;
            if (!again || now + leak < soonest) {
                soonest = now + leak;
            }
            again = true;
        }
        g->next_leak_ns = again ? soonest : 0;
    }
    return TF_OK;
}

tf_status_t tf_gov_next_deadline(const tf_gov_t *g, tf_ns_t *abs_ns)
{
    bool have = false;
    tf_ns_t best = 0;
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        const tf_partition_t *p = tf_acct_get(&g->acct, i);
        if (p != NULL && p->in_use && p->nmembers > 0) {
            tf_ns_t d = p->window_start_ns + p->window_ns;
            if (!have || d < best) {
                best = d;
                have = true;
            }
        }
    }
    if (g->next_leak_ns != 0 && (!have || g->next_leak_ns < best)) {
        best = g->next_leak_ns;
        have = true;
    }
    if (!have) {
        return TF_ENOENT;
    }
    *abs_ns = best;
    return TF_OK;
}

uint32_t tf_gov_shutdown(tf_gov_t *g)
{
    uint32_t failures = 0;
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        const tf_partition_t *p = tf_acct_get(&g->acct, i);
        if (p != NULL && p->in_use) {
            failures += restore_part(g, i);
            for (int k = 0; k < TF_MAX_MEMBERS; k++) {
                if (g->parts[i].members[k].in_use) {
                    (void)g->plat.arm_cpu(g->plat.ctx, g->parts[i].members[k].pid, 0);
                    g->parts[i].members[k].cpu_timer_armed = false;
                    g->parts[i].members[k].cpu_deadline_ns = 0;
                }
            }
        }
    }
    g->next_leak_ns = 0;
    return failures;
}

size_t tf_gov_format_partitions(const tf_gov_t *g, char *buf, size_t len)
{
    size_t used = 0;
    if (len == 0) {
        return 0;
    }
    buf[0] = '\0';
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        const tf_partition_t *p = tf_acct_get(&g->acct, i);
        if (p == NULL || !p->in_use) {
            continue;
        }
        char line[384];
        const tf_gpart_t *gp = &g->parts[i];
        int n = snprintf(line, sizeof line,
                         "%s budget=%u.%02u%% window_ns=%llu mode=%s members=%u consumed_ns=%llu budget_ns=%llu "
                         "debt_ns=%llu windows=%llu overruns=%llu max_overshoot_ns=%llu enforced=%d incomplete=%d\n",
                         p->name, p->budget_bp / 100u, p->budget_bp % 100u, (unsigned long long)p->window_ns,
                         gp->mode == TF_MODE_HARD ? "hard" : "adaptive", count_members(gp),
                         (unsigned long long)tf_acct_consumed(p), (unsigned long long)p->budget_ns,
                         (unsigned long long)p->debt_ns,
                         (unsigned long long)p->windows, (unsigned long long)p->overruns,
                         (unsigned long long)p->max_overshoot_ns, gp->enforced ? 1 : 0, p->incomplete ? 1 : 0);
        if (n < 0 || (size_t)n >= sizeof line || used + (size_t)n >= len) {
            break;
        }
        memcpy(buf + used, line, (size_t)n);
        used += (size_t)n;
        buf[used] = '\0';
    }
    return used;
}
