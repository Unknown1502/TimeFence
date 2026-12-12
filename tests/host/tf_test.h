/* Minimal test harness for host unit tests (no external dependencies). */
#ifndef TF_TEST_H
#define TF_TEST_H

#include <inttypes.h>
#include <stdio.h>

static int tf_checks;
static int tf_failures;

#define CHECK(cond)                                                                \
    do {                                                                           \
        tf_checks++;                                                               \
        if (!(cond)) {                                                             \
            tf_failures++;                                                         \
            fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #cond); \
        }                                                                          \
    } while (0)

#define CHECK_EQ_U64(actual, expected)                                             \
    do {                                                                           \
        uint64_t a_ = (uint64_t)(actual), e_ = (uint64_t)(expected);               \
        tf_checks++;                                                               \
        if (a_ != e_) {                                                            \
            tf_failures++;                                                         \
            fprintf(stderr, "%s:%d: %s == %" PRIu64 ", expected %" PRIu64 "\n",    \
                    __FILE__, __LINE__, #actual, a_, e_);                          \
        }                                                                          \
    } while (0)

#define CHECK_ST(actual, expected)                                                 \
    do {                                                                           \
        int a_ = (int)(actual), e_ = (int)(expected);                              \
        tf_checks++;                                                               \
        if (a_ != e_) {                                                            \
            tf_failures++;                                                         \
            fprintf(stderr, "%s:%d: %s returned %d, expected %d (%s)\n", __FILE__, \
                    __LINE__, #actual, a_, e_, #expected);                         \
        }                                                                          \
    } while (0)

#define RUN(test)                                                                  \
    do {                                                                           \
        int before_ = tf_failures;                                                 \
        test();                                                                    \
        printf("  %-48s %s\n", #test, tf_failures == before_ ? "ok" : "FAILED");   \
    } while (0)

#define TF_TEST_DONE(suite)                                                        \
    do {                                                                           \
        printf("%s: %d checks, %d failures\n", (suite), tf_checks, tf_failures);   \
        return tf_failures == 0 ? 0 : 1;                                           \
    } while (0)

#endif /* TF_TEST_H */
