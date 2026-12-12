/* Budget arithmetic: integer-only, overflow-checked. No QNX dependencies.
 *
 * A partition's budget is a share of *total machine* CPU time:
 *     budget_ns = budget_bp / 10000 * window_ns * ncpu
 * e.g. 20.00% (2000 bp) of a 10 ms window on 4 CPUs = 8 ms of CPU time per window.
 * This is a configured CPU-time *limit* for overrun control. It is not a reservation:
 * nothing here guarantees the partition can actually obtain that much CPU.
 */
#ifndef TIMEFENCE_BUDGET_H
#define TIMEFENCE_BUDGET_H

#include <stdbool.h>
#include <stdint.h>

#include "timefence/types.h"

#define TF_BP_FULL       10000u                /* 100.00 % in basis points */
#define TF_NCPU_MAX      1024u
#define TF_WINDOW_MAX_NS (10ull * TF_NS_PER_S) /* windows longer than 10 s are rejected */

/* budget_bp in 1..TF_BP_FULL, window_ns in 1..TF_WINDOW_MAX_NS, ncpu in 1..TF_NCPU_MAX.
 * Result rounds down. Returns TF_EINVAL/TF_ERANGE without touching *out on bad input. */
tf_status_t tf_budget_ns(uint32_t budget_bp, tf_ns_t window_ns, uint32_t ncpu, tf_ns_t *out);

/* Validate a partition's parameters.
 * min_window_ns is the platform floor (e.g. a few clock ticks) and must be nonzero.
 * TF_EINVAL: bp == 0, bp > 100%, or min_window_ns == 0.
 * TF_ERANGE: window outside [min_window_ns, TF_WINDOW_MAX_NS]. */
tf_status_t tf_budget_validate(uint32_t budget_bp, tf_ns_t window_ns, tf_ns_t min_window_ns);

/* True when the remaining budget is at or below the enforcement threshold epsilon_ns. */
bool tf_budget_should_enforce(tf_ns_t remaining_ns, tf_ns_t epsilon_ns);

/* CPU time to arm on EACH of `members` per-process CPU-time timers so that, before the first
 * expiry, the members together consume less than remaining_ns + members * tick_ns.
 * share = remaining / members, but never below tick_ns: a CPU-time timer cannot resolve
 * less than one clock period. TF_EINVAL if members == 0 or tick_ns == 0. */
tf_status_t tf_budget_arm_share(tf_ns_t remaining_ns, uint32_t members, tf_ns_t tick_ns, tf_ns_t *out);

#endif /* TIMEFENCE_BUDGET_H */
