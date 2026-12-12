/* spike_hog: controlled CPU burner used as the victim/target in Spikes A-C.
 *
 * Usage: spike_hog [--threads N] [--seconds S] [--prio P]
 *   N worker threads spin until S seconds of wall time pass. With --prio, the workers
 *   are set to SCHED_RR priority P (needs PROCMGR_AID_PRIORITY above the unprivileged max).
 *   Prints its pid first so the governor spikes can target it.
 *
 * STATUS: POSIX only, written for QNX 8.0. NOT YET COMPILED OR RUN on QNX.
 */
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdlib.h>

#include "spike_common.h"

#define MAX_THREADS 64

static atomic_int g_stop;
static volatile unsigned long g_sink[MAX_THREADS];

static void *worker(void *arg)
{
    size_t idx = (size_t)(uintptr_t)arg;
    unsigned long n = 0;
    while (!atomic_load_explicit(&g_stop, memory_order_relaxed)) {
        n++;
    }
    g_sink[idx] = n; /* keep the loop from being optimised away */
    return NULL;
}

int main(int argc, char **argv)
{
    int nthreads = 1, seconds = 30, prio = -1;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--threads") == 0 && i + 1 < argc) {
            nthreads = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--seconds") == 0 && i + 1 < argc) {
            seconds = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--prio") == 0 && i + 1 < argc) {
            prio = atoi(argv[++i]);
        } else {
            fprintf(stderr, "usage: %s [--threads N] [--seconds S] [--prio P]\n", argv[0]);
            return 2;
        }
    }
    if (nthreads < 1 || nthreads > MAX_THREADS || seconds < 1) {
        fprintf(stderr, "spike_hog: threads must be 1..%d, seconds >= 1\n", MAX_THREADS);
        return 2;
    }

    printf("spike_hog pid=%d threads=%d seconds=%d prio=%d\n", (int)getpid(), nthreads, seconds, prio);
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
            fprintf(stderr, "spike_hog: pthread_create(%d): %s\n", i, strerror(rc));
            atomic_store(&g_stop, 1);
            for (int j = 0; j < i; j++) {
                pthread_join(th[j], NULL);
            }
            return 1;
        }
    }

    sp_sleep_ns((int64_t)seconds * NS_PER_S);
    atomic_store(&g_stop, 1);
    for (int i = 0; i < nthreads; i++) {
        pthread_join(th[i], NULL);
    }

    int64_t cpu = sp_clock_ns(CLOCK_PROCESS_CPUTIME_ID);
    printf("spike_hog done pid=%d self_cpu_ns=%lld\n", (int)getpid(), (long long)cpu);
    return 0;
}
