/* CPU-time accounting engine. Pure C11, no QNX calls, no floating point.
 * Invariant for every member: last_ns >= base_ns, so (last - base) never underflows. */
#include <string.h>

#include "timefence/acct.h"
#include "timefence/budget.h"

static tf_ns_t sat_add(tf_ns_t a, tf_ns_t b)
{
    return a > UINT64_MAX - b ? UINT64_MAX : a + b;
}

static tf_ns_t used(const tf_member_t *m)
{
    return m->last_ns - m->base_ns;
}

static tf_partition_t *part_ptr(tf_acct_t *a, int part)
{
    if (a == NULL || part < 0 || part >= TF_MAX_PARTITIONS || !a->parts[part].in_use) {
        return NULL;
    }
    return &a->parts[part];
}

static tf_member_t *find_member(tf_acct_t *a, int32_t pid, tf_partition_t **p_out, uint32_t *idx_out)
{
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        tf_partition_t *p = &a->parts[i];
        if (!p->in_use) {
            continue;
        }
        for (uint32_t j = 0; j < p->nmembers; j++) {
            if (p->members[j].pid == pid) {
                *p_out = p;
                *idx_out = j;
                return &p->members[j];
            }
        }
    }
    return NULL;
}

/* Retire a member: its consumption this window moves to retired_ns; the slot is compacted. */
static void drop_member(tf_partition_t *p, uint32_t idx)
{
    p->retired_ns = sat_add(p->retired_ns, used(&p->members[idx]));
    p->nmembers--;
    p->members[idx] = p->members[p->nmembers];
    memset(&p->members[p->nmembers], 0, sizeof p->members[0]);
}

bool tf_name_valid(const char *name)
{
    if (name == NULL) {
        return false;
    }
    size_t n = 0;
    if (name[0] == '-') {
        return false; /* never look like a command-line option (audit F4) */
    }
    for (; name[n] != '\0'; n++) {
        char c = name[n];
        if (n >= TF_NAME_MAX - 1) {
            return false;
        }
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' ||
              c == '-')) {
            return false;
        }
    }
    return n > 0;
}

tf_status_t tf_acct_init(tf_acct_t *a, uint32_t ncpu, tf_ns_t min_window_ns)
{
    if (a == NULL || ncpu == 0 || min_window_ns == 0) {
        return TF_EINVAL;
    }
    if (ncpu > TF_NCPU_MAX) {
        return TF_ERANGE;
    }
    memset(a, 0, sizeof *a);
    a->ncpu = ncpu;
    a->min_window_ns = min_window_ns;
    return TF_OK;
}

static uint32_t reserved_bp(const tf_partition_t *p)
{
    return p->pending_bp > p->budget_bp ? p->pending_bp : p->budget_bp;
}

uint32_t tf_acct_committed_bp(const tf_acct_t *a)
{
    uint32_t sum = 0; /* at most TF_MAX_PARTITIONS * TF_BP_FULL: fits easily */
    for (int i = 0; a != NULL && i < TF_MAX_PARTITIONS; i++) {
        if (a->parts[i].in_use) {
            sum += reserved_bp(&a->parts[i]);
        }
    }
    return sum;
}

tf_status_t tf_acct_find(const tf_acct_t *a, const char *name, int *part_out)
{
    if (a == NULL || name == NULL || part_out == NULL) {
        return TF_EINVAL;
    }
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        if (a->parts[i].in_use && strcmp(a->parts[i].name, name) == 0) {
            *part_out = i;
            return TF_OK;
        }
    }
    return TF_ENOENT;
}

tf_status_t tf_acct_create(tf_acct_t *a, const char *name, uint32_t budget_bp, tf_ns_t window_ns,
                           tf_ns_t now_ns, int *part_out)
{
    if (a == NULL || part_out == NULL || !tf_name_valid(name)) {
        return TF_EINVAL;
    }
    tf_status_t st = tf_budget_validate(budget_bp, window_ns, a->min_window_ns);
    if (st != TF_OK) {
        return st;
    }
    int existing;
    if (tf_acct_find(a, name, &existing) == TF_OK) {
        return TF_EEXIST;
    }
    if (tf_acct_committed_bp(a) + budget_bp > TF_BP_FULL) {
        return TF_ENOSPC;
    }
    tf_ns_t budget_ns;
    st = tf_budget_ns(budget_bp, window_ns, a->ncpu, &budget_ns);
    if (st != TF_OK) {
        return st; /* defensive: tf_budget_validate() above already excludes every overflow */
    }
    if (budget_ns == 0) {
        return TF_ERANGE; /* a zero-length budget would enforce immediately */
    }
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        tf_partition_t *p = &a->parts[i];
        if (p->in_use) {
            continue;
        }
        memset(p, 0, sizeof *p);
        p->in_use = true;
        memcpy(p->name, name, strlen(name) + 1); /* length checked by tf_name_valid */
        p->budget_bp = budget_bp;
        p->window_ns = window_ns;
        p->budget_ns = budget_ns;
        p->window_start_ns = now_ns;
        *part_out = i;
        return TF_OK;
    }
    return TF_ENOSPC;
}

tf_status_t tf_acct_modify(tf_acct_t *a, int part, uint32_t budget_bp, tf_ns_t window_ns)
{
    tf_partition_t *p = part_ptr(a, part);
    if (p == NULL) {
        return TF_ENOENT;
    }
    tf_status_t st = tf_budget_validate(budget_bp, window_ns, a->min_window_ns);
    if (st != TF_OK) {
        return st;
    }
    tf_ns_t budget_ns;
    st = tf_budget_ns(budget_bp, window_ns, a->ncpu, &budget_ns);
    if (st != TF_OK) {
        return st; /* defensive, see tf_acct_create */
    }
    if (budget_ns == 0) {
        return TF_ERANGE;
    }
    uint32_t others = tf_acct_committed_bp(a) - reserved_bp(p);
    uint32_t mine = budget_bp > p->budget_bp ? budget_bp : p->budget_bp;
    if (others + mine > TF_BP_FULL) {
        return TF_ENOSPC;
    }
    p->pending_bp = budget_bp;
    p->pending_window_ns = window_ns;
    return TF_OK;
}

tf_status_t tf_acct_remove(tf_acct_t *a, int part)
{
    tf_partition_t *p = part_ptr(a, part);
    if (p == NULL) {
        return TF_ENOENT;
    }
    if (p->nmembers > 0) {
        return TF_EBUSY; /* would orphan members that may still be demoted (audit F5) */
    }
    memset(p, 0, sizeof *p);
    return TF_OK;
}

const tf_partition_t *tf_acct_get(const tf_acct_t *a, int part)
{
    return part_ptr((tf_acct_t *)a, part);
}

tf_status_t tf_acct_join(tf_acct_t *a, int part, int32_t pid, tf_ns_t cpu_now_ns)
{
    if (a == NULL || pid <= 0) {
        return TF_EINVAL;
    }
    tf_partition_t *p = part_ptr(a, part);
    if (p == NULL) {
        return TF_ENOENT;
    }
    tf_partition_t *owner;
    uint32_t idx;
    if (find_member(a, pid, &owner, &idx) != NULL) {
        return TF_EEXIST;
    }
    if (p->nmembers >= TF_MAX_MEMBERS) {
        return TF_ENOSPC;
    }
    tf_member_t *m = &p->members[p->nmembers++];
    m->pid = pid;
    m->base_ns = cpu_now_ns;
    m->last_ns = cpu_now_ns;
    return TF_OK;
}

tf_status_t tf_acct_part_of(const tf_acct_t *a, int32_t pid, int *part_out)
{
    if (a == NULL || part_out == NULL) {
        return TF_EINVAL;
    }
    tf_partition_t *p;
    uint32_t idx;
    if (find_member((tf_acct_t *)a, pid, &p, &idx) == NULL) {
        return TF_ENOENT;
    }
    *part_out = (int)(p - a->parts);
    return TF_OK;
}

tf_status_t tf_acct_observe(tf_acct_t *a, int32_t pid, tf_ns_t cpu_ns)
{
    if (a == NULL) {
        return TF_EINVAL;
    }
    tf_partition_t *p;
    uint32_t idx;
    tf_member_t *m = find_member(a, pid, &p, &idx);
    if (m == NULL) {
        return TF_ENOENT;
    }
    if (cpu_ns >= m->last_ns) {
        m->last_ns = cpu_ns;
        return TF_OK;
    }
    /* The clock went backwards: keep what was seen, rebase, and say so. */
    p->retired_ns = sat_add(p->retired_ns, used(m));
    m->base_ns = cpu_ns;
    m->last_ns = cpu_ns;
    p->anomalies++;
    p->incomplete = true;
    return TF_OK;
}

tf_status_t tf_acct_leave(tf_acct_t *a, int32_t pid, tf_ns_t cpu_final_ns)
{
    if (a == NULL) {
        return TF_EINVAL;
    }
    tf_partition_t *p;
    uint32_t idx;
    tf_member_t *m = find_member(a, pid, &p, &idx);
    if (m == NULL) {
        return TF_ENOENT;
    }
    if (cpu_final_ns >= m->last_ns) {
        m->last_ns = cpu_final_ns;
    } else {
        p->anomalies++;
        p->incomplete = true;
    }
    drop_member(p, idx);
    return TF_OK;
}

tf_status_t tf_acct_exited(tf_acct_t *a, int32_t pid)
{
    if (a == NULL) {
        return TF_EINVAL;
    }
    tf_partition_t *p;
    uint32_t idx;
    if (find_member(a, pid, &p, &idx) == NULL) {
        return TF_ENOENT;
    }
    p->incomplete = true; /* CPU time since the last observation cannot be read after death */
    drop_member(p, idx);
    return TF_OK;
}

tf_ns_t tf_acct_consumed(const tf_partition_t *p)
{
    if (p == NULL) {
        return 0;
    }
    tf_ns_t sum = p->retired_ns;
    for (uint32_t i = 0; i < p->nmembers; i++) {
        sum = sat_add(sum, used(&p->members[i]));
    }
    return sum;
}

tf_ns_t tf_acct_remaining(const tf_partition_t *p)
{
    if (p == NULL) {
        return 0;
    }
    tf_ns_t c = sat_add(p->debt_ns, tf_acct_consumed(p));
    return p->budget_ns > c ? p->budget_ns - c : 0;
}

static void apply_pending(const tf_acct_t *a, tf_partition_t *p)
{
    if (p->pending_bp != 0) {
        tf_ns_t budget_ns; /* validated by tf_acct_modify; recomputed, never assumed */
        if (tf_budget_ns(p->pending_bp, p->pending_window_ns, a->ncpu, &budget_ns) == TF_OK && budget_ns > 0) {
            p->budget_bp = p->pending_bp;
            p->window_ns = p->pending_window_ns;
            p->budget_ns = budget_ns;
        }
        p->pending_bp = 0;
        p->pending_window_ns = 0;
    }
}

tf_status_t tf_acct_window_roll(tf_acct_t *a, int part, tf_ns_t now_ns, tf_window_summary_t *out)
{
    tf_partition_t *p = part_ptr(a, part);
    if (p == NULL) {
        return TF_ENOENT;
    }
    tf_window_summary_t s;
    s.start_ns = p->window_start_ns;
    s.end_ns = now_ns;
    s.budget_ns = p->budget_ns;
    s.consumed_ns = tf_acct_consumed(p);
    tf_ns_t charged_ns = sat_add(p->debt_ns, s.consumed_ns);
    s.overshoot_ns = charged_ns > s.budget_ns ? charged_ns - s.budget_ns : 0;
    s.incomplete = p->incomplete;
    s.anomalies = p->anomalies;

    p->windows++;
    if (s.overshoot_ns > 0) {
        p->overruns++;
        if (s.overshoot_ns > p->max_overshoot_ns) {
            p->max_overshoot_ns = s.overshoot_ns;
        }
    }
    if (out != NULL) {
        *out = s;
    }

    p->debt_ns = s.overshoot_ns;
    apply_pending(a, p);
    for (uint32_t i = 0; i < p->nmembers; i++) {
        p->members[i].base_ns = p->members[i].last_ns;
    }
    p->retired_ns = 0;
    p->incomplete = false;
    p->anomalies = 0;
    p->window_start_ns = now_ns;
    return TF_OK;
}

tf_status_t tf_acct_restart_window(tf_acct_t *a, int part, tf_ns_t now_ns)
{
    tf_partition_t *p = part_ptr(a, part);
    if (p == NULL) {
        return TF_ENOENT;
    }
    apply_pending(a, p);
    for (uint32_t i = 0; i < p->nmembers; i++) {
        p->members[i].base_ns = p->members[i].last_ns;
    }
    p->retired_ns = 0;
    p->debt_ns = 0;
    p->incomplete = false;
    p->anomalies = 0;
    p->window_start_ns = now_ns;
    return TF_OK;
}
