/* tf_hog: controlled CPU burner for TimeFence scenarios.
 *
 *   tf_hog [--threads N] [--seconds S] [--prio P] [--spawn-children K]
 *
 * N worker threads spin for S seconds of wall time. --prio sets the workers to SCHED_RR priority P (needs root or
 * the priority ability). --spawn-children K forks K short busy children after start (scenario S6: children are NOT
 * enrolled automatically, which is a documented limit). With --prio the main thread runs at P+10 (max 62) so it can
 * always stop the workers, even on one CPU. Prints "tf_hog pid=<pid>" first so a test can enrol it, and
 * "tf_hog done pid=<pid> self_cpu_ns=<ns>" at the end, where self_cpu_ns is this process's own CPU clock. */
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAX_THREADS 64
#define NS_PER_S 1000000000LL

static atomic_int g_stop;
static int g_escape = -1; /* >0: a worker that finds itself below this priority raises itself back (scenario S5) */
static volatile unsigned long g_sink[MAX_THREADS];

static void *worker(void *arg)
{
    size_t idx = (size_t)(uintptr_t)arg;
    unsigned long n = 0;
    while (!atomic_load_explicit(&g_stop, memory_order_relaxed)) {
        n++;
        if (g_escape > 0 && (n & 0x3FFFu) == 0) {
            int pol;
            struct sched_param sp;
            if (pthread_getschedparam(pthread_self(), &pol, &sp) == 0 && sp.sched_priority < g_escape) {
                sp.sched_priority = g_escape;
                (void)pthread_setschedparam(pthread_self(), pol, &sp);
            }
        }
    }
    g_sink[idx] = n;
    return NULL;
}

int main(int argc, char **argv)
{
    int nthreads = 1, seconds = 30, prio = -1, children = 0, late_threads = 0, late_after_ms = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--threads") == 0 && i + 1 < argc) {
            nthreads = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--seconds") == 0 && i + 1 < argc) {
            seconds = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            prio = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--spawn-children") == 0 && i + 1 < argc) {
            children = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--escape") == 0 && i + 1 < argc) {
            g_escape = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--late-threads") == 0 && i + 1 < argc) {
            late_threads = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--late-after-ms") == 0 && i + 1 < argc) {
            late_after_ms = atoi(argv[++i]);
        } else {
            fprintf(stderr,
                    "usage: %s [--threads N] [--seconds S] [--prio P] [--spawn-children K] [--escape P] "
                    "[--late-threads K --late-after-ms M]\n",
                    argv[0]);
            return 2;
        }
    }
    if (nthreads < 1 || nthreads + late_threads > MAX_THREADS || late_threads < 0 || late_after_ms < 0 ||
        seconds < 1 || children < 0 || children > 32 || late_after_ms >= seconds * 1000) {
        fprintf(stderr, "tf_hog: threads+late-threads 1..%d, seconds >= 1, children 0..32, late-after < seconds\n",
                MAX_THREADS);
        return 2;
    }
    printf("tf_hog pid=%d threads=%d seconds=%d prio=%d\n", (int)getpid(), nthreads, seconds, prio);
    fflush(stdout);

    pthread_t th[MAX_THREADS];
    for (int i = 0; i < nthreads; i++) {
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        if (prio > 0) {
            struct sched_param sp = { .sched_priority = prio };
            pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED);
            pthread_attr_setschedpolicy(&attr, SCHED_RR);
            pthread_attr_setschedparam(&attr, &sp);
        }
        int rc = pthread_create(&th[i], &attr, worker, (void *)(uintptr_t)i);
        pthread_attr_destroy(&attr);
        if (rc != 0) {
            fprintf(stderr, "tf_hog: pthread_create(%d): %s\n", i, strerror(rc));
            atomic_store(&g_stop, 1);
            for (int j = 0; j < i; j++) {
                pthread_join(th[j], NULL);
            }
            return 1;
        }
    }
    if (prio > 0) {
        /* The controlling thread must outrank the workers, or on a single CPU it can never run to stop them. */
        struct sched_param mp = { .sched_priority = prio + 10 < 62 ? prio + 10 : 62 };
        if (pthread_setschedparam(pthread_self(), SCHED_RR, &mp) != 0) {
            fprintf(stderr, "tf_hog: cannot raise the main thread above the workers: %s\n", strerror(errno));
        }
    }
    for (int k = 0; k < children; k++) {
        pid_t c = fork();
        if (c == 0) {
            unsigned long n = 0;
            struct timespec t0, t;
            clock_gettime(CLOCK_MONOTONIC, &t0);
            do {
                n++;
                clock_gettime(CLOCK_MONOTONIC, &t);
            } while ((t.tv_sec - t0.tv_sec) * NS_PER_S + (t.tv_nsec - t0.tv_nsec) < 200000000LL);
            g_sink[0] = n;
            _exit(0);
        }
    }
    int total = nthreads;
    if (late_threads > 0) {
        struct timespec lt = { late_after_ms / 1000, (long)(late_after_ms % 1000) * 1000000L };
        while (nanosleep(&lt, &lt) != 0 && errno == EINTR) {
        }
        for (int i = 0; i < late_threads; i++) {
            pthread_attr_t attr;
            pthread_attr_init(&attr);
            if (prio > 0) {
                struct sched_param sp = { .sched_priority = prio };
                pthread_attr_setinheritsched(&attr, PTHREAD_EXPLICIT_SCHED);
                pthread_attr_setschedpolicy(&attr, SCHED_RR);
                pthread_attr_setschedparam(&attr, &sp);
            }
            if (pthread_create(&th[total], &attr, worker, (void *)(uintptr_t)total) == 0) {
                total++;
            }
            pthread_attr_destroy(&attr);
        }
        printf("tf_hog late_threads_created=%d at_ms=%d\n", total - nthreads, late_after_ms);
        fflush(stdout);
    }
    {
        int rest_ms = seconds * 1000 - (late_threads > 0 ? late_after_ms : 0);
        struct timespec rt = { rest_ms / 1000, (long)(rest_ms % 1000) * 1000000L };
        while (nanosleep(&rt, &rt) != 0 && errno == EINTR) {
        }
    }
    atomic_store(&g_stop, 1);
    for (int i = 0; i < total; i++) {
        pthread_join(th[i], NULL);
    }
    while (wait(NULL) > 0) {
    }
    struct timespec cpu;
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &cpu);
    printf("tf_hog done pid=%d self_cpu_ns=%lld\n", (int)getpid(), (long long)cpu.tv_sec * NS_PER_S + cpu.tv_nsec);
    return 0;
}
