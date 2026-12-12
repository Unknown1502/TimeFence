/* Shared helpers for the feasibility-gate spikes (QNX 8.0 target only).
 *
 * STATUS: written against the QNX SDP 8.0 documentation (see docs/QNX_API_MATRIX.md).
 * NOT YET COMPILED OR RUN: no QNX SDP on the development machine (docs/ENVIRONMENT.md).
 *
 * Output contract for every spike:
 *   ENV,<key>,<value>          environment facts for the run record
 *   CSV,<spike>,<fields...>    raw measurements
 *   RESULT <id> PASS|FAIL|INFO <detail>
 */
#ifndef TF_SPIKE_COMMON_H
#define TF_SPIKE_COMMON_H

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/utsname.h>

#define NS_PER_S 1000000000LL

static inline int64_t sp_ts_ns(const struct timespec *t)
{
    return (int64_t)t->tv_sec * NS_PER_S + (int64_t)t->tv_nsec;
}

static inline struct timespec sp_ns_ts(int64_t ns)
{
    struct timespec t;
    t.tv_sec = (time_t)(ns / NS_PER_S);
    t.tv_nsec = (long)(ns % NS_PER_S);
    return t;
}

/* Returns -1 on failure (errno preserved), never a fake value. */
static inline int64_t sp_clock_ns(clockid_t id)
{
    struct timespec t;
    if (clock_gettime(id, &t) != 0) {
        return -1;
    }
    return sp_ts_ns(&t);
}

static inline void sp_sleep_ns(int64_t ns)
{
    struct timespec t = sp_ns_ts(ns);
    while (nanosleep(&t, &t) != 0 && errno == EINTR) {
    }
}

#define SP_RESULT(id, ok, ...)                                         \
    do {                                                               \
        printf("RESULT %s %s ", (id), (ok) ? "PASS" : "FAIL");         \
        printf(__VA_ARGS__);                                           \
        printf("\n");                                                  \
        fflush(stdout);                                                \
    } while (0)

#define SP_INFO(id, ...)                                               \
    do {                                                               \
        printf("RESULT %s INFO ", (id));                               \
        printf(__VA_ARGS__);                                           \
        printf("\n");                                                  \
        fflush(stdout);                                                \
    } while (0)

/* Facts every run record needs: OS build, tick, CPUs, identity. */
static inline void sp_print_env(const char *spike)
{
    struct utsname u;
    struct timespec res;
    printf("ENV,spike,%s\n", spike);
    if (uname(&u) == 0) {
        printf("ENV,uname,%s %s %s %s\n", u.sysname, u.release, u.version, u.machine);
    }
    if (clock_getres(CLOCK_MONOTONIC, &res) == 0) {
        printf("ENV,clock_res_ns,%lld\n", (long long)sp_ts_ns(&res));
    }
    printf("ENV,ncpu_online,%ld\n", sysconf(_SC_NPROCESSORS_ONLN));
    printf("ENV,pid,%d\nENV,uid,%d\nENV,euid,%d\n", (int)getpid(), (int)getuid(), (int)geteuid());
    fflush(stdout);
}

#endif /* TF_SPIKE_COMMON_H */
