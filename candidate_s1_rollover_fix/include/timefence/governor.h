/* Governor core: event-driven budget-exhaustion detection and enforcement policy.
 * Pure C. Every system interaction goes through tf_platform_t, so the same logic runs against
 * a fake platform in host tests and against the QNX platform in timefenced.
 *
 * Claims (and non-claims):
 *   - Bounded, event-driven CPU-overrun control for ENROLLED processes only. A process is affected
 *     only after an explicit `join` (or `tf run`); nothing is discovered or adopted automatically.
 *   - Not a reservation, not a minimum-share guarantee, not zero-overshoot (overshoot is measured and
 *     reported), not certified isolation, not fork-proof (children are not enrolled automatically).
 *   - adaptive mode demotes the enrolled threads to the lowest priority until the next window, so the
 *     partition may still use otherwise idle CPU. hard mode (explicit opt-in) stops the enrolled
 *     processes with SIGSTOP until the next window.
 *
 * Event loop contract (single-threaded; the caller serialises all calls):
 *   tf_gov_command()   control text from /dev/timefence/ctl
 *   tf_gov_on_budget() a per-process CPU-time timer pulse fired for pid
 *   tf_gov_on_exit()   process death notification
 *   tf_gov_on_timer()  the single monotonic deadline from tf_gov_next_deadline() passed
 *   tf_gov_shutdown()  restore every demoted/stopped member (SIGTERM path)
 */
#ifndef TIMEFENCE_GOVERNOR_H
#define TIMEFENCE_GOVERNOR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "timefence/acct.h"
#include "timefence/config.h"
#include "timefence/types.h"

#define TF_LOW_PRIO         1  /* adaptive enforcement priority; 0 is the idle thread, never used */
#define TF_MAX_SAVED_TIDS   32 /* threads remembered per enforced member; more are counted, not demoted */
#define TF_SCAN_TIDS        64 /* tids requested per enumeration */
#define TF_EV_RING          512
#define TF_LEAK_MIN_NS      (5ull * TF_NS_PER_MS)

/* All functions return 0 on success or a positive errno value. */
typedef struct {
    void *ctx;
    int (*now_ns)(void *ctx, tf_ns_t *out);                    /* monotonic clock */
    int (*read_cpu)(void *ctx, int32_t pid, tf_ns_t *out);     /* process CPU-time clock; error = gone */
    int (*list_tids)(void *ctx, int32_t pid, int32_t *tids, int max, int *n_out);
    int (*get_sched)(void *ctx, int32_t pid, int32_t tid, int *policy, int *prio);
    int (*set_sched)(void *ctx, int32_t pid, int32_t tid, int policy, int prio);
    int (*arm_cpu)(void *ctx, int32_t pid, tf_ns_t rel_ns);    /* 0 = disarm; creates the timer on demand */
    int (*release)(void *ctx, int32_t pid);                    /* delete the member's timer */
    int (*stop_proc)(void *ctx, int32_t pid);                  /* hard mode */
    int (*cont_proc)(void *ctx, int32_t pid);
    int (*arm_cpu_abs)(void *ctx, int32_t pid, tf_ns_t deadline_ns);
    int (*cpu_timer_expired)(void *ctx, int32_t pid, bool *expired);
} tf_platform_t;

typedef enum {
    TF_EV_NONE = 0,
    TF_EV_CREATE,  /* a=budget_bp b=window_ns */
    TF_EV_MODIFY,  /* a=pending budget_bp b=pending window_ns */
    TF_EV_REMOVE,
    TF_EV_JOIN,    /* pid */
    TF_EV_EXIT,    /* pid; the window is flagged incomplete */
    TF_EV_PULSE,   /* budget timer pulse; a=consumed_ns b=budget_ns */
    TF_EV_ENFORCE, /* a=threads demoted (or procs stopped) b=failures c=consumed_ns */
    TF_EV_RESTORE, /* a=threads restored b=failures */
    TF_EV_WINDOW,  /* a=current-window CPU ns b=budget_ns c=flags d=debt-adjusted overshoot_ns */
    TF_EV_LEAK,    /* pid; a=tid b=1 if the thread re-raised its priority, 0 if it is new */
    TF_EV_ERROR    /* err = errno of a failed platform call; a = operation code */
} tf_ev_kind_t;

typedef struct {
    uint64_t seq; /* 1, 2, 3, ... never reused */
    tf_ns_t ts_ns;
    tf_ev_kind_t kind;
    char part[TF_NAME_MAX];
    int32_t pid;
    int32_t err;
    uint64_t a, b, c, d;
} tf_event_t;

typedef struct {
    int32_t tid;
    int policy;
    int prio;
} tf_saved_t;

typedef struct {
    bool in_use;
    bool enforced;
    int32_t pid;
    tf_ns_t cpu_now_ns;
    tf_ns_t cpu_deadline_ns;
    bool cpu_timer_armed;
    uint32_t nsaved;
    uint32_t truncated; /* threads beyond TF_MAX_SAVED_TIDS: not demoted */
    tf_saved_t saved[TF_MAX_SAVED_TIDS];
} tf_gmember_t;

typedef struct {
    tf_mode_t mode;          /* configured mode */
    tf_mode_t enforced_mode; /* mode used by the active enforcement */
    bool enforced;
    tf_gmember_t members[TF_MAX_MEMBERS];
} tf_gpart_t;

typedef struct {
    tf_acct_t acct;
    tf_platform_t plat;
    tf_ns_t tick_ns;
    int32_t self_pid;
    tf_gpart_t parts[TF_MAX_PARTITIONS];
    tf_ns_t next_leak_ns; /* 0 = no leak scan scheduled */
    tf_event_t ring[TF_EV_RING];
    uint64_t next_seq;
    uint64_t pulses, enforcements, restores, leaks, platform_errors;
} tf_gov_t;

/* tick_ns: resolution of the CPU-time clock (also the enforcement threshold epsilon and the floor
 * for the accounting window). min_window_ns is derived as 5 ticks. */
tf_status_t tf_gov_init(tf_gov_t *g, const tf_platform_t *plat, uint32_t ncpu, tf_ns_t tick_ns, int32_t self_pid);

/* One control line. `reply` is always NUL-terminated ("OK ..." / "ERR ..."), single line, printable ASCII. */
tf_status_t tf_gov_command(tf_gov_t *g, const char *buf, size_t len, char *reply, size_t reply_len);

tf_status_t tf_gov_on_budget(tf_gov_t *g, int32_t pid);
tf_status_t tf_gov_on_exit(tf_gov_t *g, int32_t pid);
tf_status_t tf_gov_on_timer(tf_gov_t *g);
/* Absolute monotonic time of the next deadline (window end or leak check). TF_ENOENT when none. */
tf_status_t tf_gov_next_deadline(const tf_gov_t *g, tf_ns_t *abs_ns);
/* Restore everything. Returns the number of restore failures (0 = clean). Members stay enrolled. */
uint32_t tf_gov_shutdown(tf_gov_t *g);

/* Text views. Return bytes written (excluding NUL), always NUL-terminated if len > 0, truncated at whole lines. */
size_t tf_gov_format_partitions(const tf_gov_t *g, char *buf, size_t len);
size_t tf_event_format(const tf_event_t *ev, char *buf, size_t len);
/* Events with seq > since, as lines, whole events only. *next_since is the seq to pass next time.
 * Events older than the ring are gone; *lost (if non-NULL) reports how many were skipped. */
size_t tf_gov_events_since(const tf_gov_t *g, uint64_t since, char *buf, size_t len, uint64_t *next_since,
                           uint64_t *lost);

const char *tf_ev_name(tf_ev_kind_t k);

#endif /* TIMEFENCE_GOVERNOR_H */
