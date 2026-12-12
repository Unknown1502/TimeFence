/* CPU-time accounting engine: partitions, members, windows. Pure C, no QNX calls.
 *
 * The governor feeds it cumulative per-process CPU-time readings (from the process
 * CPU-time clock). The engine turns them into per-window consumption.
 * Contract for callers:
 *   - observe every member immediately before tf_acct_window_roll(): the roll rebases
 *     members on their *last observed* value;
 *   - CPU-time used between a member's last observation and its death is unobservable;
 *     such windows are flagged `incomplete`, never silently treated as exact.
 */
#ifndef TIMEFENCE_ACCT_H
#define TIMEFENCE_ACCT_H

#include <stdbool.h>
#include <stdint.h>

#include "timefence/types.h"

#define TF_MAX_PARTITIONS 16
#define TF_MAX_MEMBERS    64 /* per partition */
#define TF_NAME_MAX       16 /* including the terminating NUL */

typedef struct {
    int32_t pid;     /* > 0 */
    tf_ns_t base_ns; /* CPU clock value at window start or at join */
    tf_ns_t last_ns; /* latest observed CPU clock value */
} tf_member_t;

typedef struct {
    bool in_use;
    char name[TF_NAME_MAX];
    uint32_t budget_bp;
    tf_ns_t window_ns;
    tf_ns_t budget_ns;       /* derived from bp, window and ncpu */
    uint32_t pending_bp;     /* reconfiguration applied at the next window roll; 0 = none */
    tf_ns_t pending_window_ns;
    tf_ns_t window_start_ns; /* monotonic time the current window began */
    tf_ns_t retired_ns;      /* this window's consumption by members that left or died */
    tf_ns_t debt_ns;          /* prior-window charge not yet repaid by unused budget */
    bool incomplete;         /* this window has CPU time that could not be observed */
    uint32_t anomalies;      /* this window: CPU clock went backwards (pid reuse?) */
    uint32_t nmembers;
    tf_member_t members[TF_MAX_MEMBERS];
    uint64_t windows;         /* completed windows */
    uint64_t overruns;        /* completed windows with effective charge > budget */
    tf_ns_t max_overshoot_ns; /* worst effective charge - budget seen in a completed window */
} tf_partition_t;

typedef struct {
    uint32_t ncpu;
    tf_ns_t min_window_ns;
    tf_partition_t parts[TF_MAX_PARTITIONS];
} tf_acct_t;

typedef struct {
    tf_ns_t start_ns;
    tf_ns_t end_ns;
    tf_ns_t budget_ns;
    tf_ns_t consumed_ns;
    tf_ns_t overshoot_ns; /* consumed plus incoming debt - budget when positive, else 0 */
    bool incomplete;
    uint32_t anomalies;
} tf_window_summary_t;

tf_status_t tf_acct_init(tf_acct_t *a, uint32_t ncpu, tf_ns_t min_window_ns);

/* 1..TF_NAME_MAX-1 chars of [A-Za-z0-9_-], first char not '-'. */
bool tf_name_valid(const char *name);

/* Sum over partitions of max(current, pending) budget_bp: a pending change reserves the
 * larger of its two values until it takes effect, so the total can never exceed 100%. */
uint32_t tf_acct_committed_bp(const tf_acct_t *a);

/* Name: 1..15 chars of [A-Za-z0-9_-]. Total budget across partitions must stay <= 100%. */
tf_status_t tf_acct_create(tf_acct_t *a, const char *name, uint32_t budget_bp, tf_ns_t window_ns,
                           tf_ns_t now_ns, int *part_out);
/* Validated now; takes effect at the next window roll. */
tf_status_t tf_acct_modify(tf_acct_t *a, int part, uint32_t budget_bp, tf_ns_t window_ns);
/* TF_EBUSY while the partition still has members: callers must restore and remove every member
 * first, so no process is left demoted with nobody tracking it. */
tf_status_t tf_acct_remove(tf_acct_t *a, int part);
tf_status_t tf_acct_find(const tf_acct_t *a, const char *name, int *part_out);
const tf_partition_t *tf_acct_get(const tf_acct_t *a, int part);

/* Membership. A pid belongs to at most one partition. Only CPU time used after the join counts. */
tf_status_t tf_acct_join(tf_acct_t *a, int part, int32_t pid, tf_ns_t cpu_now_ns);
/* Orderly leave with a final reading: its consumption this window is kept. */
tf_status_t tf_acct_leave(tf_acct_t *a, int32_t pid, tf_ns_t cpu_final_ns);
/* Death: final CPU time unknown. Last observed consumption kept; window flagged incomplete. */
tf_status_t tf_acct_exited(tf_acct_t *a, int32_t pid);
/* Record a cumulative CPU-time reading. A reading lower than the previous one is an anomaly
 * (e.g. pid reuse): consumption seen so far is kept, the member is rebased, the window is
 * flagged incomplete. */
tf_status_t tf_acct_observe(tf_acct_t *a, int32_t pid, tf_ns_t cpu_ns);
tf_status_t tf_acct_part_of(const tf_acct_t *a, int32_t pid, int *part_out);

/* CPU consumed in the current window; excludes carryover debt. */
tf_ns_t tf_acct_consumed(const tf_partition_t *p);
/* Budget remaining after current-window CPU consumption and carryover debt. */
tf_ns_t tf_acct_remaining(const tf_partition_t *p);

/* Close the current window (summary to *out if non-NULL), update stats, carry any effective
 * overrun as debt against future windows, apply pending reconfiguration, and start a new window
 * at now_ns with every member rebased. */
tf_status_t tf_acct_window_roll(tf_acct_t *a, int part, tf_ns_t now_ns, tf_window_summary_t *out);

/* Start a new window at now_ns WITHOUT counting the old one (no stats, no summary): for a partition that was idle
 * (no members) and becomes active, so its first window is a full window with no prior activation's debt. Applies a
 * pending reconfiguration and rebases members, like a roll. */
tf_status_t tf_acct_restart_window(tf_acct_t *a, int part, tf_ns_t now_ns);

#endif /* TIMEFENCE_ACCT_H */
