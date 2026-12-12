/* timefenced: TimeFence governor daemon for QNX 8.0.
 *
 * Single-threaded event loop: one dispatch channel serves the resource manager (three nodes under /dev/timefence) and every pulse
 * (per-process CPU-time budget timers, one monotonic deadline timer, process-death notifications, signals).
 * No polling loop: with no enrolled process the daemon blocks in MsgReceive and uses no CPU.
 *
 *   ctl (/dev/timefence/ctl)    root only (0600). write one control line, read the one-line reply on the same open.
 *   partitions                 world-readable snapshot, one line per partition.
 *   events                     world-readable event stream (per-open cursor; returns 0 bytes when nothing is new).
 *
 * Safety properties (see docs/STARTUP_REPORT.md and docs/LIMITS.md):
 *   - starts with NO partitions and NO members; nothing is adopted automatically, nothing runs at boot;
 *   - only processes explicitly enrolled through ctl are ever touched; the daemon itself and pids 0/1 are refused;
 *   - SIGTERM/SIGINT restore every demoted/stopped member before exit (verified by the target tests);
 *   - SIGKILL or a crash CANNOT restore: threads demoted at that moment stay at the lowest priority.
 *   - --exit-after S bounds the lifetime of test runs. */
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/dispatch.h>
#include <sys/neutrino.h>
#include <sys/procmgr.h>
#include <unistd.h>

struct tf_ocb;
#define IOFUNC_OCB_T struct tf_ocb
#include <sys/iofunc.h>

#include "platform_qnx.h"
#include "timefence/governor.h"

#define VERSION "0.1-rc1"
#define REPLY_MAX 160
#define VIEW_MAX 8192

typedef enum { K_CTL = 0, K_PART, K_EVENTS } kind_t;

typedef struct tf_ocb {
    iofunc_ocb_t hdr; /* must be first */
    kind_t kind;
    char reply[REPLY_MAX];
    size_t reply_len;
    uint64_t since;
} tf_ocb_t;

static tf_gov_t g_gov;
static tfq_ctx_t g_q;
static dispatch_t *g_dpp;
static iofunc_attr_t g_attr[3];
static int g_coid = -1, g_code_stop, g_code_timer, g_code_budget, g_code_death;
static timer_t g_deadline_timer;
static volatile sig_atomic_t g_stop;

static void logf_(const char *fmt, const char *arg)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    fprintf(stderr, "[timefenced %ld.%03ld] ", (long)t.tv_sec, t.tv_nsec / 1000000L);
    fprintf(stderr, fmt, arg);
    fputc('\n', stderr);
    fflush(stderr);
}

/* ---- deadline timer ------------------------------------------------------------------------ */

static void rearm_deadline(void)
{
    struct itimerspec it;
    tf_ns_t abs_ns = 0;
    memset(&it, 0, sizeof it);
    if (tf_gov_next_deadline(&g_gov, &abs_ns) == TF_OK) {
        it.it_value.tv_sec = (time_t)(abs_ns / TF_NS_PER_S);
        it.it_value.tv_nsec = (long)(abs_ns % TF_NS_PER_S);
        if (it.it_value.tv_sec == 0 && it.it_value.tv_nsec == 0) {
            it.it_value.tv_nsec = 1; /* zero would disarm */
        }
    }
    if (timer_settime(g_deadline_timer, TIMER_ABSTIME, &it, NULL) != 0) {
        logf_("timer_settime(deadline) failed: %s", strerror(errno));
    }
}

/* ---- pulses -------------------------------------------------------------------------------- */

static int on_budget(message_context_t *ctp, int code, unsigned flags, void *h)
{
    (void)code, (void)flags, (void)h;
    (void)tf_gov_on_budget(&g_gov, ctp->msg->pulse.value.sival_int);
    rearm_deadline();
    return 0;
}

static int on_death(message_context_t *ctp, int code, unsigned flags, void *h)
{
    (void)code, (void)flags, (void)h;
    (void)tf_gov_on_exit(&g_gov, ctp->msg->pulse.value.sival_int); /* ENOENT for the many non-members: ignored */
    rearm_deadline();
    return 0;
}

static int on_timer(message_context_t *ctp, int code, unsigned flags, void *h)
{
    (void)ctp, (void)code, (void)flags, (void)h;
    (void)tf_gov_on_timer(&g_gov);
    rearm_deadline();
    return 0;
}

static int on_stop(message_context_t *ctp, int code, unsigned flags, void *h)
{
    (void)ctp, (void)code, (void)flags, (void)h;
    g_stop = 1;
    return 0;
}

static void sig_handler(int sig)
{
    (void)sig;
    g_stop = 1;
    (void)MsgSendPulse(g_coid, SIGEV_PULSE_PRIO_INHERIT, g_code_stop, 0); /* wake the dispatch loop */
}

/* ---- resource manager ---------------------------------------------------------------------- */

static IOFUNC_OCB_T *ocb_calloc(resmgr_context_t *ctp, IOFUNC_ATTR_T *attr)
{
    (void)ctp;
    tf_ocb_t *o = calloc(1, sizeof *o);
    if (o != NULL) {
        o->kind = (kind_t)(attr - g_attr);
    }
    return o;
}

static void ocb_free(IOFUNC_OCB_T *ocb)
{
    free(ocb);
}

static int st_to_errno(tf_status_t st)
{
    switch (st) {
    case TF_OK:
        return EOK;
    case TF_ERANGE:
        return ERANGE;
    case TF_ENOSPC:
        return ENOSPC;
    case TF_EEXIST:
        return EEXIST;
    case TF_ENOENT:
        return ENOENT;
    case TF_EBUSY:
        return EBUSY;
    case TF_EINVAL:
        break;
    }
    return EINVAL;
}

static int io_write(resmgr_context_t *ctp, io_write_t *msg, RESMGR_OCB_T *ocb_)
{
    tf_ocb_t *ocb = (tf_ocb_t *)ocb_;
    int s = iofunc_write_verify(ctp, msg, &ocb->hdr, NULL);
    if (s != EOK) {
        return s;
    }
    if ((msg->i.xtype & _IO_XTYPE_MASK) != _IO_XTYPE_NONE) {
        return ENOSYS;
    }
    if (ocb->kind != K_CTL) {
        return EBADF;
    }
    size_t n = msg->i.nbytes;
    if (n == 0 || n >= TF_CMD_MAX_LEN) {
        return EMSGSIZE;
    }
    char buf[TF_CMD_MAX_LEN];
    if (resmgr_msgget(ctp, buf, n, sizeof msg->i) != (ssize_t)n) {
        return EIO;
    }
    tf_status_t st = tf_gov_command(&g_gov, buf, n, ocb->reply, sizeof ocb->reply);
    ocb->reply_len = strlen(ocb->reply);
    if (ocb->reply_len + 1 < sizeof ocb->reply) {
        ocb->reply[ocb->reply_len++] = '\n';
        ocb->reply[ocb->reply_len] = '\0';
    }
    rearm_deadline();
    if (st != TF_OK) {
        return st_to_errno(st); /* the reason is still readable on this open */
    }
    _IO_SET_WRITE_NBYTES(ctp, (int)n);
    return EOK;
}

static int serve_text(resmgr_context_t *ctp, io_read_t *msg, tf_ocb_t *ocb, const char *text, size_t len)
{
    size_t off = (size_t)ocb->hdr.offset;
    size_t avail = off < len ? len - off : 0;
    size_t n = (size_t)msg->i.nbytes < avail ? (size_t)msg->i.nbytes : avail;
    _IO_SET_READ_NBYTES(ctp, (int)n);
    if (n == 0) {
        return _RESMGR_NPARTS(0);
    }
    ocb->hdr.offset += (off_t)n;
    SETIOV(&ctp->iov[0], (void *)(uintptr_t)(text + off), n); /* text is static or lives in the ocb: valid until the reply is sent */
    return _RESMGR_NPARTS(1);
}

static int io_read(resmgr_context_t *ctp, io_read_t *msg, RESMGR_OCB_T *ocb_)
{
    tf_ocb_t *ocb = (tf_ocb_t *)ocb_;
    int s = iofunc_read_verify(ctp, msg, &ocb->hdr, NULL);
    if (s != EOK) {
        return s;
    }
    if ((msg->i.xtype & _IO_XTYPE_MASK) != _IO_XTYPE_NONE) {
        return ENOSYS;
    }
    static char view[VIEW_MAX];
    switch (ocb->kind) {
    case K_CTL:
        return serve_text(ctp, msg, ocb, ocb->reply, ocb->reply_len);
    case K_PART: {
        size_t len = tf_gov_format_partitions(&g_gov, view, sizeof view);
        return serve_text(ctp, msg, ocb, view, len);
    }
    case K_EVENTS: {
        uint64_t lost = 0, next = ocb->since;
        size_t cap = (size_t)msg->i.nbytes < sizeof view ? (size_t)msg->i.nbytes : sizeof view;
        if (cap == 0) {
            _IO_SET_READ_NBYTES(ctp, 0);
            return _RESMGR_NPARTS(0);
        }
        size_t len = tf_gov_events_since(&g_gov, ocb->since, view, cap, &next, &lost);
        ocb->since = next;
        if (lost > 0 && len + 48 < cap) { /* tell the reader it fell behind */
            char head[48];
            int hn = snprintf(head, sizeof head, "ev=LOST a=%llu\n", (unsigned long long)lost);
            if (hn > 0) {
                memmove(view + hn, view, len + 1);
                memcpy(view, head, (size_t)hn);
                len += (size_t)hn;
            }
        }
        _IO_SET_READ_NBYTES(ctp, (int)len);
        if (len == 0) {
            return _RESMGR_NPARTS(0);
        }
        SETIOV(&ctp->iov[0], view, len);
        return _RESMGR_NPARTS(1);
    }
    }
    return EINVAL;
}

static int attach_node(const char *path, kind_t k, mode_t mode, resmgr_connect_funcs_t *cf, resmgr_io_funcs_t *iof)
{
    resmgr_attr_t ra;
    memset(&ra, 0, sizeof ra);
    ra.nparts_max = 1;
    ra.msg_max_size = 4096;
    iofunc_attr_init(&g_attr[k], S_IFCHR | mode, NULL, NULL);
    static iofunc_funcs_t ocb_funcs = { .nfuncs = _IOFUNC_NFUNCS, .ocb_calloc = ocb_calloc, .ocb_free = ocb_free };
    static iofunc_mount_t mount = { .funcs = &ocb_funcs };
    g_attr[k].mount = &mount;
    if (resmgr_attach(g_dpp, &ra, path, _FTYPE_ANY, 0, cf, iof, &g_attr[k]) == -1) {
        logf_("resmgr_attach failed: %s", strerror(errno));
        return -1;
    }
    return 0;
}

/* ---- main ---------------------------------------------------------------------------------- */

static int register_death(void)
{
    struct sigevent ev;
    SIGEV_PULSE_INIT(&ev, g_coid, SIGEV_PULSE_PRIO_INHERIT, g_code_death, 0);
    SIGEV_MAKE_UPDATEABLE(&ev); /* the kernel fills value.sival_int with the pid */
    if (MsgRegisterEvent(&ev, SYSMGR_COID) != 0) {
        logf_("MsgRegisterEvent failed: %s", strerror(errno));
        return -1;
    }
    if (procmgr_event_notify_add(PROCMGR_EVENT_PROCESS_DEATH, &ev) == -1) {
        logf_("procmgr_event_notify_add failed: %s", strerror(errno));
        return -1;
    }
    return 0;
}

int main(int argc, char **argv)
{
    int prio = 40, exit_after_s = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            prio = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--exit-after") == 0 && i + 1 < argc) {
            exit_after_s = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--version") == 0) {
            printf("timefenced %s\n", VERSION);
            return 0;
        } else {
            fprintf(stderr, "usage: %s [--prio N (2..63, default 40)] [--exit-after SECONDS] [--version]\n", argv[0]);
            return 2;
        }
    }
    if (prio < 2 || prio > 63 || exit_after_s < 0) {
        fprintf(stderr, "invalid arguments\n");
        return 2;
    }
    if (geteuid() != 0) {
        fprintf(stderr, "timefenced must run as root: changing another process's scheduling needs privilege "
                        "(unprivileged SchedSet on another process fails with ESRCH, results/qnx-gate/2026-12-10_c4_isolation)\n");
        return 2;
    }
    int probe = open("/dev/timefence/ctl", O_RDONLY);
    if (probe != -1) {
        close(probe);
        fprintf(stderr, "timefenced is already running (/dev/timefence/ctl exists)\n");
        return 2;
    }
    long ncpu = sysconf(_SC_NPROCESSORS_ONLN);
    unsigned long long tick = tfq_clock_tick_ns();
    if (ncpu < 1 || tick == 0) {
        fprintf(stderr, "cannot determine CPU count or clock resolution\n");
        return 1;
    }
    if (ncpu > 1) {
        logf_("WARNING: %s CPUs online; multi-CPU operation is NOT validated (see docs/LIMITS.md)", "more than one");
    }

    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    sp.sched_priority = prio;
    if (SchedSet(0, 0, SCHED_RR, &sp) == -1) {
        logf_("SchedSet(self) failed: %s", strerror(errno));
        return 1;
    }

    /* FIXED_PRIORITY: a received message or pulse must NOT lower this thread to the sender's priority. A prio-10 client
     * (tf) would otherwise make the governor runnable only at 10 and a prio-30 hog could starve it. */
    int chid = ChannelCreate(_NTO_CHF_FIXED_PRIORITY | _NTO_CHF_UNBLOCK | _NTO_CHF_DISCONNECT |
                             _NTO_CHF_COID_DISCONNECT | _NTO_CHF_SENDER_LEN); /* REPLY_LEN is rejected with EINVAL on 8.0.0 (chfprobe.log) */
    if (chid == -1) {
        logf_("ChannelCreate failed: %s", strerror(errno));
        return 1;
    }
    g_dpp = dispatch_create_channel(chid, 0);
    if (g_dpp == NULL) {
        logf_("dispatch_create failed: %s", strerror(errno));
        return 1;
    }
    g_coid = message_connect(g_dpp, MSG_FLAG_SIDE_CHANNEL);
    g_code_budget = pulse_attach(g_dpp, MSG_FLAG_ALLOC_PULSE, 0, on_budget, NULL);
    g_code_death = pulse_attach(g_dpp, MSG_FLAG_ALLOC_PULSE, 0, on_death, NULL);
    g_code_timer = pulse_attach(g_dpp, MSG_FLAG_ALLOC_PULSE, 0, on_timer, NULL);
    g_code_stop = pulse_attach(g_dpp, MSG_FLAG_ALLOC_PULSE, 0, on_stop, NULL);
    if (g_coid == -1 || g_code_budget == -1 || g_code_death == -1 || g_code_timer == -1 || g_code_stop == -1) {
        logf_("pulse setup failed: %s", strerror(errno));
        return 1;
    }

    tf_platform_t plat;
    tfq_platform_init(&plat, &g_q, g_coid, prio, g_code_budget);
    if (tf_gov_init(&g_gov, &plat, (uint32_t)ncpu, (tf_ns_t)tick, (int32_t)getpid()) != TF_OK) {
        logf_("%s", "tf_gov_init failed");
        return 1;
    }

    struct sigevent tev;
    SIGEV_PULSE_INIT(&tev, g_coid, prio, g_code_timer, 0);
    if (timer_create(CLOCK_MONOTONIC, &tev, &g_deadline_timer) != 0) {
        logf_("timer_create(deadline) failed: %s", strerror(errno));
        return 1;
    }
    if (register_death() != 0) {
        return 1;
    }

    resmgr_connect_funcs_t cf;
    resmgr_io_funcs_t iof;
    iofunc_func_init(_RESMGR_CONNECT_NFUNCS, &cf, _RESMGR_IO_NFUNCS, &iof);
    iof.read = io_read;
    iof.write = io_write;
    if (attach_node("/dev/timefence/ctl", K_CTL, 0600, &cf, &iof) != 0 ||
        attach_node("/dev/timefence/partitions", K_PART, 0444, &cf, &iof) != 0 ||
        attach_node("/dev/timefence/events", K_EVENTS, 0444, &cf, &iof) != 0) {
        return 1;
    }

    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = sig_handler;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);

    if (exit_after_s > 0) {
        timer_t t;
        struct sigevent ev;
        struct itimerspec it;
        SIGEV_PULSE_INIT(&ev, g_coid, prio, g_code_stop, 0);
        memset(&it, 0, sizeof it);
        it.it_value.tv_sec = exit_after_s;
        if (timer_create(CLOCK_MONOTONIC, &ev, &t) != 0 || timer_settime(t, 0, &it, NULL) != 0) {
            logf_("--exit-after timer failed: %s", strerror(errno));
            return 1;
        }
    }

    char num[32];
    struct sched_param self;
    memset(&self, 0, sizeof self);
    int self_pol = SchedGet(0, 0, &self);
    snprintf(num, sizeof num, "%d/policy %d", self.sched_priority, self_pol);
    logf_("own priority=%s", num);
    snprintf(num, sizeof num, "%ld", ncpu);
    logf_("started: no partitions, no members; online CPUs=%s", num);
    snprintf(num, sizeof num, "%llu", tick);
    logf_("clock tick ns=%s", num);

    dispatch_context_t *ctp = dispatch_context_alloc(g_dpp);
    while (!g_stop) {
        dispatch_context_t *got = dispatch_block(ctp);
        if (got == NULL) {
            if (errno == EINTR) {
                continue;
            }
            logf_("dispatch_block failed: %s", strerror(errno));
            break;
        }
        ctp = got;
        dispatch_handler(ctp);
    }

    uint32_t failures = tf_gov_shutdown(&g_gov);
    snprintf(num, sizeof num, "%u", (unsigned)failures);
    logf_("shutdown: restore failures=%s", num);
    struct timespec cpu;
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &cpu);
    char stats[200];
    snprintf(stats, sizeof stats, "pulses=%llu enforcements=%llu restores=%llu leaks=%llu platform_errors=%llu cpu_ns=%llu",
             (unsigned long long)g_gov.pulses, (unsigned long long)g_gov.enforcements,
             (unsigned long long)g_gov.restores, (unsigned long long)g_gov.leaks,
             (unsigned long long)g_gov.platform_errors,
             (unsigned long long)cpu.tv_sec * TF_NS_PER_S + (unsigned long long)cpu.tv_nsec);
    logf_("stats: %s", stats);
    return failures == 0 ? 0 : 1;
}
