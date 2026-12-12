#!/usr/bin/env python3
# Draft F1 edits applied to the SCRATCH copy only (scratchpad/f1/b). The repository is never written by this script.
import sys

root = sys.argv[1]


def edit(path, old, new, count=1):
    p = root + "/" + path
    s = open(p, encoding="utf-8", newline="").read()
    assert s.count(old) == count, (path, old[:60], s.count(old))
    s = s.replace(old, new)
    open(p, "w", encoding="utf-8", newline="").write(s)


H = "include/timefence/governor.h"
C = "src/core/governor.c"
PH = "src/qnx/platform_qnx.h"
PC = "src/qnx/platform_qnx.c"
D = "src/qnx/timefenced.c"

# ---- governor.h
edit(H,
     "    int (*cont_proc)(void *ctx, int32_t pid);\n} tf_platform_t;",
     "    int (*cont_proc)(void *ctx, int32_t pid);\n"
     "    /* OPTIONAL (NULL allowed) and it must stay the LAST member: the host tests initialise this struct positionally.\n"
     "     * *out = time (ns) the CPU-time timer of pid still had left when arm_cpu() was last called for it (0 = it had already\n"
     "     * expired, or it was not armed). EAGAIN = unknown. DIAGNOSTIC ONLY: no enforcement decision may depend on it. */\n"
     "    int (*arm_prev_ns)(void *ctx, int32_t pid, tf_ns_t *out);\n} tf_platform_t;")
edit(H,
     "    TF_EV_ERROR    /* err = errno of a failed platform call; a = operation code */\n} tf_ev_kind_t;",
     "    TF_EV_ERROR,   /* err = errno of a failed platform call; a = operation code */\n"
     "    TF_EV_REARM    /* diagnostic: a budget timer was re-armed although the previous arm had expired and its pulse was not yet\n"
     "                    * handled. a=new share_ns b=remaining ns of the previous arm (0) c=1 */\n} tf_ev_kind_t;")
edit(H,
     "    uint32_t truncated; /* threads beyond TF_MAX_SAVED_TIDS: not demoted */\n",
     "    uint32_t truncated; /* threads beyond TF_MAX_SAVED_TIDS: not demoted */\n"
     "    bool arm_outstanding; /* diagnostic: armed, and no budget pulse handled since */\n")
edit(H,
     "    uint64_t pulses, enforcements, restores, leaks, platform_errors;\n} tf_gov_t;",
     "    uint64_t pulses, enforcements, restores, leaks, platform_errors;\n"
     "    /* diagnostic counters (never read by a decision): arm calls; re-arms while the previous arm's pulse was still\n"
     "     * unhandled; the subset where that previous arm had already expired; pulses handled with no outstanding arm */\n"
     "    uint64_t arms, rearms_outstanding, rearms_expired, pulses_unarmed;\n} tf_gov_t;")

# ---- governor.c
edit(C,
     "    case TF_EV_ERROR:\n        return \"ERROR\";\n",
     "    case TF_EV_ERROR:\n        return \"ERROR\";\n    case TF_EV_REARM:\n        return \"REARM\";\n")
edit(C,
     "        (void)g->plat.arm_cpu(g->plat.ctx, m->pid, 0);\n        if (gp->enforced_mode == TF_MODE_HARD) {",
     "        (void)g->plat.arm_cpu(g->plat.ctx, m->pid, 0);\n        m->arm_outstanding = false; /* disarmed: no pulse is expected any more */\n"
     "        if (gp->enforced_mode == TF_MODE_HARD) {")
edit(C,
     "        if (m->in_use) {\n            int rc = g->plat.arm_cpu(g->plat.ctx, m->pid, share);\n            if (rc != 0) {\n                err_event(g, part, m->pid, OP_ARM, rc);\n            }\n        }\n",
     "        if (m->in_use) {\n"
     "            bool was_outstanding = m->arm_outstanding;\n"
     "            int rc = g->plat.arm_cpu(g->plat.ctx, m->pid, share);\n"
     "            g->arms++;\n"
     "            if (rc != 0) {\n"
     "                err_event(g, part, m->pid, OP_ARM, rc);\n"
     "                continue; /* arm state unknown: leave the diagnostic flag as it was */\n"
     "            }\n"
     "            if (was_outstanding) {\n"
     "                tf_ns_t prev = 0;\n"
     "                bool known = g->plat.arm_prev_ns != NULL && g->plat.arm_prev_ns(g->plat.ctx, m->pid, &prev) == 0;\n"
     "                g->rearms_outstanding++;\n"
     "                if (known && prev == 0) {\n"
     "                    g->rearms_expired++;\n"
     "                    emit(g, TF_EV_REARM, part, m->pid, 0, share, 0, 1);\n"
     "                }\n"
     "            }\n"
     "            m->arm_outstanding = true;\n"
     "        }\n")
edit(C,
     "    g->pulses++;\n    observe_all(g, part);\n",
     "    g->pulses++;\n"
     "    tf_gmember_t *bm = gm_find(&g->parts[part], pid);\n"
     "    if (bm != NULL) {\n"
     "        if (!bm->arm_outstanding) {\n"
     "            g->pulses_unarmed++; /* a pulse nobody is waiting for: stale after a disarm, or a duplicate */\n"
     "        }\n"
     "        bm->arm_outstanding = false;\n"
     "    }\n"
     "    observe_all(g, part);\n")
edit(C,
     "                    (void)g->plat.arm_cpu(g->plat.ctx, g->parts[i].members[k].pid, 0);\n",
     "                    (void)g->plat.arm_cpu(g->plat.ctx, g->parts[i].members[k].pid, 0);\n"
     "                    g->parts[i].members[k].arm_outstanding = false;\n")

# ---- platform_qnx.h
edit(PH,
     "    timer_t timer;\n    int used;\n} tfq_timer_t;",
     "    timer_t timer;\n    int used;\n    long long last_prev_ns; /* remaining time reported by the last timer_settime() on this timer */\n    int last_prev_valid;\n} tfq_timer_t;")

# ---- platform_qnx.c
edit(PC,
     "    struct itimerspec it;\n    memset(&it, 0, sizeof it);\n    it.it_value.tv_sec = (time_t)(rel_ns / TF_NS_PER_S);\n    it.it_value.tv_nsec = (long)(rel_ns % TF_NS_PER_S);\n    errno = 0;\n    if (timer_settime(t->timer, 0, &it, NULL) != 0) {",
     "    struct itimerspec it, old;\n    memset(&it, 0, sizeof it);\n    memset(&old, 0, sizeof old);\n    it.it_value.tv_sec = (time_t)(rel_ns / TF_NS_PER_S);\n    it.it_value.tv_nsec = (long)(rel_ns % TF_NS_PER_S);\n    errno = 0;\n    if (timer_settime(t->timer, 0, &it, &old) != 0) {")
edit(PC,
     "        diag_once(&seen_set, \"arm:timer_settime\", e);\n        return e;\n    }\n    return 0;\n}\n",
     "        diag_once(&seen_set, \"arm:timer_settime\", e);\n        return e;\n    }\n"
     "    t->last_prev_ns = (long long)old.it_value.tv_sec * 1000000000LL + (long long)old.it_value.tv_nsec;\n"
     "    t->last_prev_valid = 1;\n"
     "    return 0;\n}\n\n"
     "static int p_arm_prev(void *c, int32_t pid, tf_ns_t *out)\n{\n"
     "    tfq_timer_t *t = find_timer((tfq_ctx_t *)c, (int)pid);\n"
     "    if (t == NULL || !t->last_prev_valid || t->last_prev_ns < 0 || out == NULL) {\n"
     "        return EAGAIN;\n"
     "    }\n"
     "    *out = (tf_ns_t)t->last_prev_ns;\n"
     "    return 0;\n}\n")
edit(PC,
     "    memset(ctx, 0, sizeof *ctx);\n    ctx->coid = coid;",
     "    memset(out, 0, sizeof *out); /* optional members stay NULL unless set below */\n    memset(ctx, 0, sizeof *ctx);\n    ctx->coid = coid;")
edit(PC,
     "    out->cont_proc = p_cont;\n}",
     "    out->cont_proc = p_cont;\n    out->arm_prev_ns = p_arm_prev;\n}")

# ---- timefenced.c
edit(D,
     "    char stats[200];\n    snprintf(stats, sizeof stats, \"pulses=%llu enforcements=%llu restores=%llu leaks=%llu platform_errors=%llu cpu_ns=%llu\",\n",
     "    char stats[360];\n    snprintf(stats, sizeof stats,\n             \"pulses=%llu enforcements=%llu restores=%llu leaks=%llu platform_errors=%llu cpu_ns=%llu \"\n             \"arms=%llu rearms_outstanding=%llu rearms_expired=%llu pulses_unarmed=%llu\",\n")
edit(D,
     "             (unsigned long long)cpu.tv_sec * TF_NS_PER_S + (unsigned long long)cpu.tv_nsec);\n    logf_(\"stats: %s\", stats);",
     "             (unsigned long long)cpu.tv_sec * TF_NS_PER_S + (unsigned long long)cpu.tv_nsec,\n"
     "             (unsigned long long)g_gov.arms, (unsigned long long)g_gov.rearms_outstanding,\n"
     "             (unsigned long long)g_gov.rearms_expired, (unsigned long long)g_gov.pulses_unarmed);\n    logf_(\"stats: %s\", stats);")
print("draft edits applied to", root)
