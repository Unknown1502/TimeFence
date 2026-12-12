/* Budget arithmetic. Integer-only; enforcement decisions never use floating point. */
#include <stddef.h>

#include "timefence/budget.h"

/* Largest product computed below: window * ncpu * bp. Proven not to overflow at compile time. */
_Static_assert(TF_WINDOW_MAX_NS * TF_NCPU_MAX <= UINT64_MAX / TF_BP_FULL,
               "budget product can overflow uint64_t: lower TF_WINDOW_MAX_NS or TF_NCPU_MAX");

tf_status_t tf_budget_ns(uint32_t budget_bp, tf_ns_t window_ns, uint32_t ncpu, tf_ns_t *out)
{
    if (out == NULL || budget_bp == 0 || budget_bp > TF_BP_FULL || window_ns == 0 || ncpu == 0) {
        return TF_EINVAL;
    }
    if (window_ns > TF_WINDOW_MAX_NS || ncpu > TF_NCPU_MAX) {
        return TF_ERANGE;
    }
    *out = window_ns * ncpu * budget_bp / TF_BP_FULL;
    return TF_OK;
}

tf_status_t tf_budget_validate(uint32_t budget_bp, tf_ns_t window_ns, tf_ns_t min_window_ns)
{
    if (budget_bp == 0 || budget_bp > TF_BP_FULL || min_window_ns == 0) {
        return TF_EINVAL;
    }
    if (window_ns < min_window_ns || window_ns > TF_WINDOW_MAX_NS) {
        return TF_ERANGE;
    }
    return TF_OK;
}

bool tf_budget_should_enforce(tf_ns_t remaining_ns, tf_ns_t epsilon_ns)
{
    return remaining_ns <= epsilon_ns;
}

tf_status_t tf_budget_arm_share(tf_ns_t remaining_ns, uint32_t members, tf_ns_t tick_ns, tf_ns_t *out)
{
    if (out == NULL || members == 0 || tick_ns == 0) {
        return TF_EINVAL;
    }
    tf_ns_t share = remaining_ns / members;
    *out = share < tick_ns ? tick_ns : share;
    return TF_OK;
}
