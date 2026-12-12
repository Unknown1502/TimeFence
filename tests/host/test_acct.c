/* covers: R2, R3, R4, R6 (see .aqg ledger Behavior Contract / docs/TEST_PLAN.md) */
#include <stdlib.h>
#include <string.h>

#include "timefence/acct.h"
#include "timefence/budget.h"
#include "tf_test.h"

#define MS TF_NS_PER_MS

static tf_acct_t A; /* large: keep off the stack */

static int setup(uint32_t ncpu)
{
    memset(&A, 0xA5, sizeof A); /* init must not rely on pre-zeroed memory */
    return tf_acct_init(&A, ncpu, 1 * MS);
}

static int mk(const char *name, uint32_t bp, tf_ns_t window)
{
    int id = -1;
    tf_status_t s = tf_acct_create(&A, name, bp, window, 0, &id);
    return s == TF_OK ? id : (int)s - 100; /* distinct negative on failure */
}

static void init_validates(void)
{
    CHECK_ST(tf_acct_init(&A, 0, 1 * MS), TF_EINVAL);
    CHECK_ST(tf_acct_init(&A, 4, 0), TF_EINVAL);
    CHECK_ST(tf_acct_init(&A, TF_NCPU_MAX + 1, 1 * MS), TF_ERANGE);
    CHECK_ST(tf_acct_init(&A, TF_NCPU_MAX, 1 * MS), TF_OK);
    CHECK_ST(setup(4), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 0);
}

static void create_derives_budget(void)
{
    setup(4);
    int id = mk("AI", 2000, 10 * MS);
    CHECK(id >= 0);
    const tf_partition_t *p = tf_acct_get(&A, id);
    CHECK(p != NULL && p->in_use);
    CHECK_EQ_U64(p->budget_ns, 8 * MS);
    CHECK(strcmp(p->name, "AI") == 0);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 2000);
    int found = -1;
    CHECK_ST(tf_acct_find(&A, "AI", &found), TF_OK);
    CHECK(found == id);
    CHECK_ST(tf_acct_find(&A, "nope", &found), TF_ENOENT);
}

static void create_rejects_invalid(void)
{
    int id = -1;
    setup(4);
    CHECK_ST(tf_acct_create(&A, "", 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "sixteen_chars_xx", 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "a b", 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "x/y", 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, NULL, 100, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "ok", 0, 10 * MS, 0, &id), TF_EINVAL);
    CHECK_ST(tf_acct_create(&A, "ok", 100, 500000, 0, &id), TF_ERANGE); /* below 1 ms floor */
    CHECK_ST(tf_acct_create(&A, "ok", 100, 10 * MS, 0, &id), TF_OK);
    CHECK_ST(tf_acct_create(&A, "ok", 100, 10 * MS, 0, &id), TF_EEXIST);
    CHECK(tf_name_valid("fifteen_chars_x"));
    CHECK(tf_name_valid("A-b_9"));
    CHECK(!tf_name_valid("sixteen_chars_xx"));
}

static void total_never_exceeds_100_percent(void)
{
    setup(1);
    CHECK(mk("a", 6000, 10 * MS) >= 0);
    CHECK(mk("b", 4000, 10 * MS) >= 0);
    int id = -1;
    CHECK_ST(tf_acct_create(&A, "c", 1, 10 * MS, 0, &id), TF_ENOSPC);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 10000);
    int a = -1;
    tf_acct_find(&A, "a", &a);
    CHECK_ST(tf_acct_remove(&A, a), TF_OK);
    CHECK_ST(tf_acct_remove(&A, a), TF_ENOENT);
    CHECK_ST(tf_acct_remove(&A, -1), TF_ENOENT);
    CHECK_ST(tf_acct_remove(&A, TF_MAX_PARTITIONS), TF_ENOENT);
    CHECK(mk("c", 5000, 10 * MS) >= 0);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 9000);
}

static void partition_table_full(void)
{
    setup(1);
    char name[TF_NAME_MAX];
    for (int i = 0; i < TF_MAX_PARTITIONS; i++) {
        snprintf(name, sizeof name, "p%d", i);
        CHECK(mk(name, 100, 10 * MS) >= 0);
    }
    int id = -1;
    CHECK_ST(tf_acct_create(&A, "extra", 100, 10 * MS, 0, &id), TF_ENOSPC);
}

static void join_rules(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS), b = mk("b", 1000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 0, 0), TF_EINVAL);
    CHECK_ST(tf_acct_join(&A, a, -5, 0), TF_EINVAL);
    CHECK_ST(tf_acct_join(&A, 99, 100, 0), TF_ENOENT);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_EEXIST);
    CHECK_ST(tf_acct_join(&A, b, 100, 0), TF_EEXIST); /* one partition per pid */
    int part = -1;
    CHECK_ST(tf_acct_part_of(&A, 100, &part), TF_OK);
    CHECK(part == a);
    CHECK_ST(tf_acct_part_of(&A, 101, &part), TF_ENOENT);
    for (int32_t pid = 200; pid < 200 + TF_MAX_MEMBERS - 1; pid++) {
        CHECK_ST(tf_acct_join(&A, a, pid, 0), TF_OK);
    }
    CHECK_ST(tf_acct_join(&A, a, 9999, 0), TF_ENOSPC);
}

static void consumption_sums_members(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS); /* 5 ms budget */
    CHECK_ST(tf_acct_join(&A, a, 100, 1000), TF_OK);
    CHECK_ST(tf_acct_join(&A, a, 200, 50ull * TF_NS_PER_S), TF_OK); /* old process, big clock */
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 0); /* pre-join CPU time never counts */
    CHECK_ST(tf_acct_observe(&A, 100, 1000 + 3 * MS), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 200, 50ull * TF_NS_PER_S + 1 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_consumed(p), 4 * MS);
    CHECK_EQ_U64(tf_acct_remaining(p), 1 * MS);
    CHECK_ST(tf_acct_observe(&A, 100, 1000 + 7 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_consumed(p), 8 * MS);
    CHECK_EQ_U64(tf_acct_remaining(p), 0); /* saturates, never wraps */
    CHECK_ST(tf_acct_observe(&A, 4242, 1), TF_ENOENT);
}

static void multicore_budget_exceeds_window_length(void)
{
    setup(4);
    int a = mk("a", 10000, 10 * MS); /* whole machine: 40 ms CPU per 10 ms window */
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 30 * MS), TF_OK); /* 3 threads busy for 10 ms */
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 30 * MS);
    CHECK_EQ_U64(tf_acct_remaining(p), 10 * MS);
}

static void clock_going_backwards_is_flagged(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 1000), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 5000), TF_OK); /* +4000 */
    CHECK_ST(tf_acct_observe(&A, 100, 200), TF_OK);  /* pid reused? */
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 4000); /* nothing lost, nothing invented */
    CHECK(p->incomplete);
    CHECK(p->anomalies == 1);
    CHECK_ST(tf_acct_observe(&A, 100, 1200), TF_OK); /* rebased at 200: +1000 */
    CHECK_EQ_U64(tf_acct_consumed(p), 5000);
}

static void exit_keeps_observed_and_flags(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    CHECK_ST(tf_acct_join(&A, a, 200, 0), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 2 * MS), TF_OK);
    CHECK_ST(tf_acct_exited(&A, 100), TF_OK);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 2 * MS);
    CHECK(p->nmembers == 1);
    CHECK(p->incomplete); /* CPU used after the last observation is unknown */
    CHECK_ST(tf_acct_exited(&A, 100), TF_ENOENT);
    int part = -1;
    CHECK_ST(tf_acct_part_of(&A, 100, &part), TF_ENOENT);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK); /* pid may be reused later */
}

static void leave_with_final_reading_is_exact(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 1000), TF_OK);
    CHECK_ST(tf_acct_leave(&A, 100, 1000 + 3 * MS), TF_OK);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 3 * MS);
    CHECK(!p->incomplete);
    CHECK(p->nmembers == 0);
    CHECK_ST(tf_acct_leave(&A, 100, 0), TF_ENOENT);
}

static void window_roll_summarises_and_rebases(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    CHECK_ST(tf_acct_join(&A, a, 200, 0), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 6 * MS), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 200, 1 * MS), TF_OK);
    CHECK_ST(tf_acct_exited(&A, 200), TF_OK);
    tf_window_summary_t s;
    memset(&s, 0, sizeof s);
    CHECK_ST(tf_acct_window_roll(&A, a, 10 * MS, &s), TF_OK);
    CHECK_EQ_U64(s.start_ns, 0);
    CHECK_EQ_U64(s.end_ns, 10 * MS);
    CHECK_EQ_U64(s.budget_ns, 5 * MS);
    CHECK_EQ_U64(s.consumed_ns, 7 * MS);
    CHECK_EQ_U64(s.overshoot_ns, 2 * MS);
    CHECK(s.incomplete);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), 0); /* fresh window */
    CHECK(!p->incomplete);
    CHECK_EQ_U64(p->window_start_ns, 10 * MS);
    CHECK(p->windows == 1 && p->overruns == 1);
    CHECK_EQ_U64(p->max_overshoot_ns, 2 * MS);
    CHECK_ST(tf_acct_observe(&A, 100, 6 * MS), TF_OK); /* same reading: no new usage */
    CHECK_EQ_U64(tf_acct_consumed(p), 0);
    CHECK_ST(tf_acct_observe(&A, 100, 7 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_consumed(p), 1 * MS);
    CHECK_ST(tf_acct_window_roll(&A, a, 20 * MS, NULL), TF_OK); /* NULL summary allowed */
    CHECK(p->windows == 2 && p->overruns == 1);
    CHECK_ST(tf_acct_window_roll(&A, 7, 20 * MS, NULL), TF_ENOENT);
}

static void modify_applies_at_next_window(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK(mk("b", 4000, 10 * MS) >= 0);
    CHECK_ST(tf_acct_modify(&A, a, 7000, 10 * MS), TF_ENOSPC); /* 7000 + 4000 > 100% */
    CHECK_ST(tf_acct_modify(&A, a, 0, 10 * MS), TF_EINVAL);
    CHECK_ST(tf_acct_modify(&A, a, 2000, 100), TF_ERANGE);
    CHECK_ST(tf_acct_modify(&A, 9, 2000, 10 * MS), TF_ENOENT);
    CHECK_ST(tf_acct_modify(&A, a, 2000, 20 * MS), TF_OK);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(p->budget_ns, 5 * MS); /* unchanged mid-window */
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 9000); /* reserves max(5000, 2000) until roll */
    CHECK_ST(tf_acct_window_roll(&A, a, 10 * MS, NULL), TF_OK);
    CHECK_EQ_U64(p->budget_ns, 4 * MS); /* 20% of 20 ms */
    CHECK_EQ_U64(p->window_ns, 20 * MS);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 6000);
}

/* A pending increase must reserve its larger share immediately, or a third partition could
 * be admitted now and the total would exceed 100% once the increase takes effect. */
static void pending_increase_reserves_budget(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK(mk("b", 3000, 10 * MS) >= 0);
    CHECK_ST(tf_acct_modify(&A, a, 6000, 10 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_committed_bp(&A), 9000);
    int id = -1;
    CHECK_ST(tf_acct_create(&A, "c", 1500, 10 * MS, 0, &id), TF_ENOSPC);
    CHECK_ST(tf_acct_create(&A, "c", 1000, 10 * MS, 0, &id), TF_OK);
    CHECK_ST(tf_acct_modify(&A, a, 6001, 10 * MS), TF_ENOSPC); /* re-modify counts others only */
    CHECK_ST(tf_acct_modify(&A, a, 6000, 10 * MS), TF_OK);
}

static void sums_saturate_instead_of_wrapping(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 0), TF_OK);
    CHECK_ST(tf_acct_join(&A, a, 200, 0), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, UINT64_MAX - 1), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 200, UINT64_MAX - 1), TF_OK);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(tf_acct_consumed(p), UINT64_MAX);
    CHECK_EQ_U64(tf_acct_remaining(p), 0);
}

static void get_rejects_bad_ids(void)
{
    setup(1);
    CHECK(tf_acct_get(&A, -1) == NULL);
    CHECK(tf_acct_get(&A, 0) == NULL); /* not in use */
    CHECK(tf_acct_get(&A, TF_MAX_PARTITIONS) == NULL);
}

static void restart_window_does_not_count_a_window(void)
{
    setup(1);
    int a = mk("a", 5000, 10 * MS);
    CHECK_ST(tf_acct_join(&A, a, 100, 3 * MS), TF_OK);
    CHECK_ST(tf_acct_observe(&A, 100, 5 * MS), TF_OK);
    CHECK_ST(tf_acct_modify(&A, a, 2500, 20 * MS), TF_OK); /* pending: applied by a restart, like a roll */
    CHECK_ST(tf_acct_restart_window(&A, a, 77 * MS), TF_OK);
    const tf_partition_t *p = tf_acct_get(&A, a);
    CHECK_EQ_U64(p->windows, 0); /* not a completed window */
    CHECK_EQ_U64(p->overruns, 0);
    CHECK_EQ_U64(p->window_start_ns, 77 * MS);
    CHECK_EQ_U64(tf_acct_consumed(p), 0); /* members rebased on their last reading */
    CHECK_EQ_U64(p->budget_bp, 2500);
    CHECK_EQ_U64(p->window_ns, 20 * MS);
    CHECK_EQ_U64(p->budget_ns, 5 * MS);
    CHECK_ST(tf_acct_observe(&A, 100, 6 * MS), TF_OK);
    CHECK_EQ_U64(tf_acct_consumed(p), 1 * MS);
    CHECK_ST(tf_acct_restart_window(&A, 5, 0), TF_ENOENT);
    CHECK_ST(tf_acct_restart_window(&A, -1, 0), TF_ENOENT);
}

int main(void)
{
    puts("test_acct");
    RUN(init_validates);
    RUN(create_derives_budget);
    RUN(create_rejects_invalid);
    RUN(total_never_exceeds_100_percent);
    RUN(partition_table_full);
    RUN(join_rules);
    RUN(consumption_sums_members);
    RUN(multicore_budget_exceeds_window_length);
    RUN(clock_going_backwards_is_flagged);
    RUN(exit_keeps_observed_and_flags);
    RUN(leave_with_final_reading_is_exact);
    RUN(window_roll_summarises_and_rebases);
    RUN(restart_window_does_not_count_a_window);
    RUN(modify_applies_at_next_window);
    RUN(pending_increase_reserves_budget);
    RUN(sums_saturate_instead_of_wrapping);
    RUN(get_rejects_bad_ids);
    TF_TEST_DONE("test_acct");
}
