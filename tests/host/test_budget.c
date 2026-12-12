/* covers: R1, R2, R5 (see .aqg ledger Behavior Contract / docs/TEST_PLAN.md) */
#include "timefence/budget.h"
#include "tf_test.h"

#define MS TF_NS_PER_MS
#define US TF_NS_PER_US

static void budget_basic(void)
{
    tf_ns_t out = 0;
    CHECK_ST(tf_budget_ns(2000, 10 * MS, 4, &out), TF_OK); /* 20% of 10 ms on 4 CPUs */
    CHECK_EQ_U64(out, 8 * MS);
    CHECK_ST(tf_budget_ns(1, 10 * MS, 1, &out), TF_OK);
    CHECK_EQ_U64(out, 1000);
    CHECK_ST(tf_budget_ns(10000, 10 * MS, 1, &out), TF_OK);
    CHECK_EQ_U64(out, 10 * MS);
}

static void budget_rounds_down(void)
{
    tf_ns_t out = 0;
    CHECK_ST(tf_budget_ns(1, 12345, 1, &out), TF_OK); /* 1.2345 ns */
    CHECK_EQ_U64(out, 1);
    CHECK_ST(tf_budget_ns(3333, 1 * MS, 3, &out), TF_OK);
    CHECK_EQ_U64(out, 999900);
}

static void budget_extremes_do_not_overflow(void)
{
    tf_ns_t out = 0;
    CHECK_ST(tf_budget_ns(TF_BP_FULL, TF_WINDOW_MAX_NS, TF_NCPU_MAX, &out), TF_OK);
    CHECK_EQ_U64(out, TF_WINDOW_MAX_NS * TF_NCPU_MAX);
}

static void budget_rejects_bad_input_without_writing(void)
{
    tf_ns_t out = 77;
    CHECK_ST(tf_budget_ns(0, 10 * MS, 1, &out), TF_EINVAL);
    CHECK_ST(tf_budget_ns(TF_BP_FULL + 1, 10 * MS, 1, &out), TF_EINVAL);
    CHECK_ST(tf_budget_ns(2000, 0, 1, &out), TF_EINVAL);
    CHECK_ST(tf_budget_ns(2000, 10 * MS, 0, &out), TF_EINVAL);
    CHECK_ST(tf_budget_ns(2000, TF_WINDOW_MAX_NS + 1, 1, &out), TF_ERANGE);
    CHECK_ST(tf_budget_ns(2000, 10 * MS, TF_NCPU_MAX + 1, &out), TF_ERANGE);
    CHECK_EQ_U64(out, 77);
}

static void validate_rules(void)
{
    CHECK_ST(tf_budget_validate(2000, 10 * MS, 1 * MS), TF_OK);
    CHECK_ST(tf_budget_validate(2000, 1 * MS, 1 * MS), TF_OK); /* window == floor */
    CHECK_ST(tf_budget_validate(2000, TF_WINDOW_MAX_NS, 1 * MS), TF_OK);
    CHECK_ST(tf_budget_validate(0, 10 * MS, 1 * MS), TF_EINVAL);
    CHECK_ST(tf_budget_validate(TF_BP_FULL + 1, 10 * MS, 1 * MS), TF_EINVAL);
    CHECK_ST(tf_budget_validate(2000, 10 * MS, 0), TF_EINVAL);
    CHECK_ST(tf_budget_validate(2000, 500 * US, 1 * MS), TF_ERANGE);
    CHECK_ST(tf_budget_validate(2000, TF_WINDOW_MAX_NS + 1, 1 * MS), TF_ERANGE);
}

static void enforce_threshold(void)
{
    CHECK(tf_budget_should_enforce(250 * US, 250 * US));
    CHECK(tf_budget_should_enforce(0, 0));
    CHECK(tf_budget_should_enforce(0, 250 * US));
    CHECK(!tf_budget_should_enforce(250 * US + 1, 250 * US));
}

static void arm_share_splits_remaining(void)
{
    tf_ns_t out = 0;
    CHECK_ST(tf_budget_arm_share(8 * MS, 4, 1 * MS, &out), TF_OK);
    CHECK_EQ_U64(out, 2 * MS);
    CHECK_ST(tf_budget_arm_share(8 * MS, 3, 1 * MS, &out), TF_OK);
    CHECK_EQ_U64(out, 2666666);
    CHECK_ST(tf_budget_arm_share(8 * MS, 1, 1 * MS, &out), TF_OK);
    CHECK_EQ_U64(out, 8 * MS);
}

static void arm_share_floors_at_tick(void)
{
    tf_ns_t out = 0;
    CHECK_ST(tf_budget_arm_share(2 * MS, 4, 1 * MS, &out), TF_OK);
    CHECK_EQ_U64(out, 1 * MS);
    CHECK_ST(tf_budget_arm_share(0, 4, 1 * MS, &out), TF_OK);
    CHECK_EQ_U64(out, 1 * MS);
}

static void arm_share_rejects_bad_input(void)
{
    tf_ns_t out = 5;
    CHECK_ST(tf_budget_arm_share(8 * MS, 0, 1 * MS, &out), TF_EINVAL);
    CHECK_ST(tf_budget_arm_share(8 * MS, 4, 0, &out), TF_EINVAL);
    CHECK_EQ_U64(out, 5);
}

/* Property: when the share is not floored, k timers armed at `share` sum to <= remaining. */
static void arm_share_never_overcommits(void)
{
    int bad = 0;
    for (tf_ns_t rem = 1; rem <= 50 * MS; rem = rem * 3 + 7) {
        for (uint32_t k = 1; k <= TF_NCPU_MAX; k = k * 2 + 1) {
            tf_ns_t share = 0;
            if (tf_budget_arm_share(rem, k, 1, &share) != TF_OK) {
                bad++;
                continue;
            }
            if (rem / k >= 1 && share * k > rem) {
                bad++;
            }
        }
    }
    CHECK(bad == 0);
}

int main(void)
{
    puts("test_budget");
    RUN(budget_basic);
    RUN(budget_rounds_down);
    RUN(budget_extremes_do_not_overflow);
    RUN(budget_rejects_bad_input_without_writing);
    RUN(validate_rules);
    RUN(enforce_threshold);
    RUN(arm_share_splits_remaining);
    RUN(arm_share_floors_at_tick);
    RUN(arm_share_rejects_bad_input);
    RUN(arm_share_never_overcommits);
    TF_TEST_DONE("test_budget");
}
