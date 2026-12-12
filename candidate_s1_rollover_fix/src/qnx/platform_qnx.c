/* QNX 8.0 platform layer. Every call here was exercised by the gate spikes (docs/GATE.md, results/qnx-gate/):
 *   read_cpu   clock_getcpuclockid(pid) + clock_gettime        (spike A)
 *   arm_cpu    timer_create(process CPU clock, SIGEV_PULSE), relative arming, one timer per clock (spike B)
 *   list_tids  DCMD_PROC_TIDSTATUS on /proc/<pid>/ctl           (spike C1)
 *   get/set    SchedGet/SchedSet                                (spike C2/C3)
 * Needs root (or the matching procmgr abilities): see docs/GATE_RESULT.md and the C4 isolation note. */
#include "platform_qnx.h"

#include <devctl.h>
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/neutrino.h>
#include <sys/procfs.h>
#include <unistd.h>

static int p_now(void *c, tf_ns_t *out)
{
    (void)c;
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) {
        return errno;
    }
    *out = (tf_ns_t)t.tv_sec * TF_NS_PER_S + (tf_ns_t)t.tv_nsec;
    return 0;
}

static int p_read_cpu(void *c, int32_t pid, tf_ns_t *out)
{
    (void)c;
    clockid_t cid;
    struct timespec t;
    errno = 0;
    int rc = clock_getcpuclockid((pid_t)pid, &cid);
    if (rc != 0) {
        return errno != 0 ? errno : ESRCH;
    }
    if (clock_gettime(cid, &t) != 0) {
        return errno != 0 ? errno : ESRCH;
    }
    *out = (tf_ns_t)t.tv_sec * TF_NS_PER_S + (tf_ns_t)t.tv_nsec;
    return 0;
}

/* devctl() returns an error number (EOK on success) and does not set errno. */
static int p_list_tids(void *c, int32_t pid, int32_t *tids, int max, int *n_out)
{
    (void)c;
    char path[40];
    (void)snprintf(path, sizeof path, "/proc/%d/ctl", (int)pid);
    int fd = open(path, O_RDONLY);
    if (fd == -1) {
        return errno;
    }
    int n = 0, rc = EOK;
    procfs_status st;
    for (int next = 1; n < max; next = (int)st.tid + 1) {
        memset(&st, 0, sizeof st);
        st.tid = (pthread_t)next;
        rc = devctl(fd, DCMD_PROC_TIDSTATUS, &st, sizeof st, NULL);
        if (rc != EOK) {
            break;
        }
        tids[n++] = (int32_t)st.tid;
    }
    close(fd);
    *n_out = n;
    /* ESRCH after the last thread is the documented terminator (C1). Any other error with no result is a failure. */
    return (rc == ESRCH || rc == EOK || n > 0) ? 0 : rc;
}

static int p_get_sched(void *c, int32_t pid, int32_t tid, int *policy, int *prio)
{
    (void)c;
    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    errno = 0;
    int pol = SchedGet((pid_t)pid, (int)tid, &sp);
    if (pol == -1) {
        return errno != 0 ? errno : ESRCH;
    }
    *policy = pol;
    *prio = sp.sched_priority;
    return 0;
}

/* Keeps the thread's other sched_param fields (sporadic) intact by reading them first. */
static int p_set_sched(void *c, int32_t pid, int32_t tid, int policy, int prio)
{
    (void)c;
    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    errno = 0;
    if (SchedGet((pid_t)pid, (int)tid, &sp) == -1) {
        return errno != 0 ? errno : ESRCH;
    }
    sp.sched_priority = prio;
    errno = 0;
    if (SchedSet((pid_t)pid, (int)tid, policy, &sp) == -1) {
        return errno != 0 ? errno : EPERM;
    }
    return 0;
}

/* One diagnostic line per call site (first failure only): enough to see WHICH QNX call failed without flooding stderr. */
static void diag_once(int *flag, const char *site, int err)
{
    if (!*flag) {
        *flag = 1;
        fprintf(stderr, "[platform] first failure at %s: errno=%d (%s)\n", site, err, strerror(err));
    }
}

static tfq_timer_t *find_timer(tfq_ctx_t *x, int pid)
{
    for (int i = 0; i < TFQ_MAX_TIMERS; i++) {
        if (x->timers[i].used && x->timers[i].pid == pid) {
            return &x->timers[i];
        }
    }
    return NULL;
}

static int p_get_or_create_timer(tfq_ctx_t *x, int32_t pid, tfq_timer_t **out)
{
    tfq_timer_t *t = find_timer(x, (int)pid);
    if (t == NULL) {
        for (int i = 0; i < TFQ_MAX_TIMERS && t == NULL; i++) {
            if (!x->timers[i].used) {
                t = &x->timers[i];
            }
        }
        if (t == NULL) {
            return ENOSPC;
        }
        clockid_t cid;
        errno = 0;
        if (clock_getcpuclockid((pid_t)pid, &cid) != 0) {
            static int seen_cid;
            diag_once(&seen_cid, "arm:clock_getcpuclockid", errno);
            return errno != 0 ? errno : ESRCH;
        }
        struct sigevent ev;
        SIGEV_PULSE_INIT(&ev, x->coid, x->pulse_prio, x->budget_code, (int)pid);
        errno = 0;
        if (timer_create(cid, &ev, &t->timer) != 0) {
            static int seen_create;
            int e = errno != 0 ? errno : EAGAIN;
            diag_once(&seen_create, "arm:timer_create", e);
            return e;
        }
        t->pid = (int)pid;
        t->used = 1;
    }
    *out = t;
    return 0;
}

static int p_arm_cpu(void *c, int32_t pid, tf_ns_t rel_ns)
{
    tfq_ctx_t *x = c;
    tfq_timer_t *t = find_timer(x, (int)pid);
    if (t == NULL && rel_ns == 0) {
        return 0; /* nothing to disarm */
    }
    int rc = p_get_or_create_timer(x, pid, &t);
    if (rc != 0) {
        return rc;
    }
    struct itimerspec it;
    memset(&it, 0, sizeof it);
    it.it_value.tv_sec = (time_t)(rel_ns / TF_NS_PER_S);
    it.it_value.tv_nsec = (long)(rel_ns % TF_NS_PER_S);
    errno = 0;
    if (timer_settime(t->timer, 0, &it, NULL) != 0) {
        static int seen_set;
        int e = errno != 0 ? errno : EINVAL;
        diag_once(&seen_set, "arm:timer_settime", e);
        return e;
    }
    return 0;
}

static int p_arm_cpu_abs(void *c, int32_t pid, tf_ns_t deadline_ns)
{
    tfq_ctx_t *x = c;
    tfq_timer_t *t = NULL;
    int rc = p_get_or_create_timer(x, pid, &t);
    if (rc != 0) {
        return rc;
    }
    struct itimerspec it;
    memset(&it, 0, sizeof it);
    it.it_value.tv_sec = (time_t)(deadline_ns / TF_NS_PER_S);
    it.it_value.tv_nsec = (long)(deadline_ns % TF_NS_PER_S);
    errno = 0;
    if (timer_settime(t->timer, TIMER_ABSTIME, &it, NULL) != 0) {
        static int seen_set_abs;
        int e = errno != 0 ? errno : EINVAL;
        diag_once(&seen_set_abs, "arm:timer_settime_absolute", e);
        return e;
    }
    return 0;
}

static int p_cpu_timer_expired(void *c, int32_t pid, bool *expired)
{
    tfq_ctx_t *x = c;
    tfq_timer_t *t = find_timer(x, (int)pid);
    if (t == NULL || expired == NULL) {
        return EINVAL;
    }
    errno = 0;
    if (timer_getexpstatus(t->timer) == 0) {
        *expired = true;
        return 0;
    }
    if (errno == EINVAL) {
        *expired = false;
        return 0;
    }
    return errno != 0 ? errno : EIO;
}

static int p_release(void *c, int32_t pid)
{
    tfq_ctx_t *x = c;
    tfq_timer_t *t = find_timer(x, (int)pid);
    if (t != NULL) {
        (void)timer_delete(t->timer);
        memset(t, 0, sizeof *t);
    }
    return 0;
}

static int p_stop(void *c, int32_t pid)
{
    (void)c;
    return kill((pid_t)pid, SIGSTOP) == 0 ? 0 : errno;
}

static int p_cont(void *c, int32_t pid)
{
    (void)c;
    return kill((pid_t)pid, SIGCONT) == 0 ? 0 : errno;
}

void tfq_platform_init(tf_platform_t *out, tfq_ctx_t *ctx, int coid, int pulse_prio, int budget_code)
{
    memset(ctx, 0, sizeof *ctx);
    ctx->coid = coid;
    ctx->pulse_prio = pulse_prio;
    ctx->budget_code = budget_code;
    out->ctx = ctx;
    out->now_ns = p_now;
    out->read_cpu = p_read_cpu;
    out->list_tids = p_list_tids;
    out->get_sched = p_get_sched;
    out->set_sched = p_set_sched;
    out->arm_cpu = p_arm_cpu;
    out->arm_cpu_abs = p_arm_cpu_abs;
    out->cpu_timer_expired = p_cpu_timer_expired;
    out->release = p_release;
    out->stop_proc = p_stop;
    out->cont_proc = p_cont;
}

unsigned long long tfq_clock_tick_ns(void)
{
    struct timespec r;
    if (clock_getres(CLOCK_MONOTONIC, &r) != 0 || r.tv_sec != 0 || r.tv_nsec <= 0) {
        return 0;
    }
    return (unsigned long long)r.tv_nsec;
}
