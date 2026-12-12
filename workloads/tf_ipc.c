/* tf_ipc: message-passing workload for scenario S9 (docs/TEST_PLAN.md: "IPC / priority inheritance: demoted client ->
 * server at prio 30; server-side CPU billed to the server, not the client partition").
 *
 *   tf_ipc server [--prio P] [--fixed] [--requests N] [--work-ms W] [--seconds S]
 *   tf_ipc client --server-pid PID --chid CHID [--requests N] [--spin-ms S] [--prio P] [--seconds S]
 *
 * server  creates a channel (FIXED_PRIORITY with --fixed: the server thread keeps its own priority; without it QNX's
 *         default applies and the receiving thread takes the sender's priority), prints "tf_ipc server pid= chid=", and for
 *         each request burns W ms of its OWN thread CPU time, then replies. Per request it records the sender's priority
 *         (struct _msg_info.priority) and its own priority while working.
 * client  is enrolled into a TimeFence partition by the harness (`tf run`). Per request it burns S ms of its own CPU
 *         (so it exceeds a small budget and is demoted), then sends one request and waits for the reply.
 * Both print their own CPU-clock reading at exit; the harness (tests/target/s9_collect.sh, s9_eval.awk) compares them with
 * the partition's accounted CPU. Nothing here enrols, signals or changes any other process. Never run without the
 * harness watchdog. NOT RUN on the target until separately authorised (docs/TRACEABILITY.md, S9). */
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/neutrino.h>
#include <time.h>
#include <unistd.h>

#define NS_PER_S 1000000000LL
#define REQ_TYPE 0x1000 /* above the I/O message range */

typedef struct {
    uint16_t type;
    uint16_t pad;
    uint32_t work_ms;
} req_t;

typedef struct {
    uint32_t served;
} rep_t;

static int64_t clk(clockid_t id)
{
    struct timespec t;
    clock_gettime(id, &t);
    return (int64_t)t.tv_sec * NS_PER_S + t.tv_nsec;
}

static void burn_thread_cpu(int64_t ns)
{
    int64_t c0 = clk(CLOCK_THREAD_CPUTIME_ID);
    while (clk(CLOCK_THREAD_CPUTIME_ID) - c0 < ns) {
    }
}

static int set_prio(int prio)
{
    struct sched_param sp = { .sched_priority = prio };
    return pthread_setschedparam(pthread_self(), SCHED_RR, &sp);
}

static int my_prio(void)
{
    struct sched_param sp;
    memset(&sp, 0, sizeof sp);
    return SchedGet(0, 0, &sp) == -1 ? -1 : sp.sched_priority;
}

static int need_int(int argc, char **argv, int *i, int lo, int hi, const char *name)
{
    if (*i + 1 >= argc) {
        fprintf(stderr, "tf_ipc: %s needs a value\n", name);
        exit(2);
    }
    char *end = NULL;
    long v = strtol(argv[++*i], &end, 10);
    if (end == argv[*i] || *end != '\0' || v < lo || v > hi) {
        fprintf(stderr, "tf_ipc: %s must be %d..%d\n", name, lo, hi);
        exit(2);
    }
    return (int)v;
}

static int run_server(int argc, char **argv)
{
    int prio = 30, fixed = 0, requests = 50, work_ms = 8, seconds = 30;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--prio") == 0) {
            prio = need_int(argc, argv, &i, 2, 62, "--prio");
        } else if (strcmp(argv[i], "--fixed") == 0) {
            fixed = 1;
        } else if (strcmp(argv[i], "--requests") == 0) {
            requests = need_int(argc, argv, &i, 1, 100000, "--requests");
        } else if (strcmp(argv[i], "--work-ms") == 0) {
            work_ms = need_int(argc, argv, &i, 1, 1000, "--work-ms");
        } else if (strcmp(argv[i], "--seconds") == 0) {
            seconds = need_int(argc, argv, &i, 1, 600, "--seconds");
        } else {
            fprintf(stderr, "tf_ipc server: unknown argument %s\n", argv[i]);
            return 2;
        }
    }
    if (set_prio(prio) != 0) {
        fprintf(stderr, "tf_ipc server: cannot set priority %d: %s\n", prio, strerror(errno));
        return 1;
    }
    int chid = ChannelCreate(fixed ? _NTO_CHF_FIXED_PRIORITY : 0);
    if (chid == -1) {
        fprintf(stderr, "tf_ipc server: ChannelCreate: %s\n", strerror(errno));
        return 1;
    }
    printf("tf_ipc server pid=%d chid=%d prio=%d fixed=%d requests=%d work_ms=%d\n", (int)getpid(), chid, prio, fixed,
           requests, work_ms);
    fflush(stdout);

    int served = 0, own_min = 1000, own_max = -1, dem_seen = 0, dem_min = 1000, dem_max = -1;
    long long work_total_ms = 0; /* sum of the work the requests asked for: what the server CPU clock must at least show */
    const int64_t t_end = clk(CLOCK_MONOTONIC) + (int64_t)seconds * NS_PER_S;
    while (served < requests && clk(CLOCK_MONOTONIC) < t_end) {
        req_t req;
        struct _msg_info info;
        uint64_t guard = 500ULL * 1000 * 1000; /* wake at least every 500 ms to check the deadline */
        TimerTimeout(CLOCK_MONOTONIC, _NTO_TIMEOUT_RECEIVE, NULL, &guard, NULL);
        int rcvid = MsgReceive(chid, &req, sizeof req, &info);
        if (rcvid == -1) {
            if (errno == ETIMEDOUT || errno == EINTR) {
                continue;
            }
            fprintf(stderr, "tf_ipc server: MsgReceive: %s\n", strerror(errno));
            return 1;
        }
        if (rcvid == 0) {
            continue; /* pulse */
        }
        rep_t rep = { 0 };
        if (info.msglen < (int)sizeof req || req.type != REQ_TYPE || req.work_ms == 0 || req.work_ms > 1000) {
            MsgError(rcvid, EINVAL);
            continue;
        }
        int p = my_prio();
        if (p < own_min) {
            own_min = p;
        }
        if (p > own_max) {
            own_max = p;
        }
        if (info.priority <= 1) { /* the sender was demoted when it sent this request */
            dem_seen++;
            if (p < dem_min) {
                dem_min = p;
            }
            if (p > dem_max) {
                dem_max = p;
            }
        }
        burn_thread_cpu((int64_t)req.work_ms * 1000000LL);
        work_total_ms += req.work_ms;
        served++;
        rep.served = (uint32_t)served;
        MsgReply(rcvid, 0, &rep, sizeof rep);
    }
    printf("tf_ipc server done served=%d requests=%d work_ms_total=%lld self_cpu_ns=%lld own_prio_min=%d own_prio_max=%d "
           "demoted_seen=%d demoted_prio_min=%d demoted_prio_max=%d\n",
           served, requests, work_total_ms, (long long)clk(CLOCK_PROCESS_CPUTIME_ID), own_min == 1000 ? -1 : own_min,
           own_max, dem_seen, dem_min == 1000 ? -1 : dem_min, dem_max);
    return served == requests ? 0 : 1;
}

static int run_client(int argc, char **argv)
{
    int server_pid = -1, chid = -1, requests = 50, spin_ms = 12, prio = 20, seconds = 60, work_ms = 8;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--server-pid") == 0) {
            server_pid = need_int(argc, argv, &i, 2, 0x7FFFFFFF, "--server-pid");
        } else if (strcmp(argv[i], "--chid") == 0) {
            chid = need_int(argc, argv, &i, 1, 0x7FFFFFFF, "--chid");
        } else if (strcmp(argv[i], "--requests") == 0) {
            requests = need_int(argc, argv, &i, 1, 100000, "--requests");
        } else if (strcmp(argv[i], "--spin-ms") == 0) {
            spin_ms = need_int(argc, argv, &i, 1, 1000, "--spin-ms");
        } else if (strcmp(argv[i], "--work-ms") == 0) {
            work_ms = need_int(argc, argv, &i, 1, 1000, "--work-ms");
        } else if (strcmp(argv[i], "--prio") == 0) {
            prio = need_int(argc, argv, &i, 2, 62, "--prio");
        } else if (strcmp(argv[i], "--seconds") == 0) {
            seconds = need_int(argc, argv, &i, 1, 600, "--seconds");
        } else {
            fprintf(stderr, "tf_ipc client: unknown argument %s\n", argv[i]);
            return 2;
        }
    }
    if (server_pid < 2 || chid < 1) {
        fprintf(stderr, "tf_ipc client: --server-pid and --chid are required\n");
        return 2;
    }
    if (set_prio(prio) != 0) {
        fprintf(stderr, "tf_ipc client: cannot set priority %d: %s\n", prio, strerror(errno));
        return 1;
    }
    int coid = ConnectAttach(0, server_pid, chid, _NTO_SIDE_CHANNEL, 0);
    if (coid == -1) {
        fprintf(stderr, "tf_ipc client: ConnectAttach: %s\n", strerror(errno));
        return 1;
    }
    printf("tf_ipc client pid=%d requests=%d spin_ms=%d prio=%d\n", (int)getpid(), requests, spin_ms, prio);
    fflush(stdout);
    int sent = 0, sent_demoted = 0, rc = 0;
    const int64_t t_end = clk(CLOCK_MONOTONIC) + (int64_t)seconds * NS_PER_S;
    for (int i = 0; i < requests && clk(CLOCK_MONOTONIC) < t_end; i++) {
        burn_thread_cpu((int64_t)spin_ms * 1000000LL);
        if (my_prio() <= 1) {
            sent_demoted++;
        }
        req_t req = { REQ_TYPE, 0, (uint32_t)work_ms };
        rep_t rep;
        uint64_t guard = 20ULL * NS_PER_S;
        TimerTimeout(CLOCK_MONOTONIC, _NTO_TIMEOUT_SEND | _NTO_TIMEOUT_REPLY, NULL, &guard, NULL);
        if (MsgSend(coid, &req, sizeof req, &rep, sizeof rep) == -1) {
            fprintf(stderr, "tf_ipc client: MsgSend: %s\n", strerror(errno));
            rc = 1;
            break;
        }
        sent++;
    }
    printf("tf_ipc client done pid=%d sent=%d sent_demoted=%d self_cpu_ns=%lld\n", (int)getpid(), sent, sent_demoted,
           (long long)clk(CLOCK_PROCESS_CPUTIME_ID));
    return rc;
}

int main(int argc, char **argv)
{
    if (argc >= 2 && strcmp(argv[1], "server") == 0) {
        return run_server(argc, argv);
    }
    if (argc >= 2 && strcmp(argv[1], "client") == 0) {
        return run_client(argc, argv);
    }
    fprintf(stderr, "usage: %s server [--prio P] [--fixed] [--requests N] [--work-ms W] [--seconds S]\n"
                    "       %s client --server-pid PID --chid CHID [--requests N] [--spin-ms S] [--work-ms W] [--prio P] [--seconds S]\n",
            argv[0], argv[0]);
    return 2;
}
