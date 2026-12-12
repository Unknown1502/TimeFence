/* QNX 8.0 implementation of tf_platform_t. QNX-only: do not include from the pure core. */
#ifndef TIMEFENCE_PLATFORM_QNX_H
#define TIMEFENCE_PLATFORM_QNX_H

#include <signal.h>
#include <time.h>

#include "timefence/governor.h"

#define TFQ_MAX_TIMERS (TF_MAX_PARTITIONS * TF_MAX_MEMBERS)

typedef struct {
    int pid;
    timer_t timer;
    int used;
} tfq_timer_t;

typedef struct {
    int coid;         /* connection to the dispatch channel (pulse target) */
    int pulse_prio;   /* priority carried by budget pulses */
    int budget_code;  /* pulse code for per-process budget timers; value.sival_int = pid */
    tfq_timer_t timers[TFQ_MAX_TIMERS];
} tfq_ctx_t;

/* Fills *out with callbacks bound to ctx. */
void tfq_platform_init(tf_platform_t *out, tfq_ctx_t *ctx, int coid, int pulse_prio, int budget_code);
/* CLOCK_MONOTONIC resolution in ns (the tick used for thresholds), 0 on failure. */
unsigned long long tfq_clock_tick_ns(void);

#endif /* TIMEFENCE_PLATFORM_QNX_H */
