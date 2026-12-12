#include <errno.h>
#include <inttypes.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/neutrino.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define CPU_PULSE_CODE (_PULSE_CODE_MINAVAIL + 1)
#define MONO_PULSE_CODE (_PULSE_CODE_MINAVAIL + 2)
#define CPU_PULSE_TAG 0x43505531
#define MONO_PULSE_TAG 0x4d4f4e31
#define MAX_TRIALS 1000
#define WATCHDOG_SECONDS 5

static volatile sig_atomic_t g_timed_out;

struct options {
    const char *mode;
    int trials;
    int budget_ms;
    int control_ms;
    int rearm;
};

struct clocks {
    int64_t mono_ns;
    int64_t cpu_ns;
};

static void on_alarm(int signo)
{
    (void)signo;
    g_timed_out = 1;
}

static int64_t clock_ns(clockid_t clock_id)
{
    struct timespec ts;

    if (clock_gettime(clock_id, &ts) != 0) {
        return -1;
    }
    return (int64_t)ts.tv_sec * INT64_C(1000000000) + ts.tv_nsec;
}

static int read_clocks(clockid_t cpu_clock, struct clocks *out)
{
    out->mono_ns = clock_ns(CLOCK_MONOTONIC);
    out->cpu_ns = clock_ns(cpu_clock);
    return out->mono_ns < 0 || out->cpu_ns < 0 ? -1 : 0;
}

static struct timespec ns_to_timespec(int64_t ns)
{
    struct timespec ts;
    ts.tv_sec = (time_t)(ns / INT64_C(1000000000));
    ts.tv_nsec = (long)(ns % INT64_C(1000000000));
    return ts;
}

static int arm_timer(timer_t timer_id, int64_t ns, struct itimerspec *old_value)
{
    struct itimerspec value;
    memset(&value, 0, sizeof value);
    value.it_value = ns_to_timespec(ns);
    return timer_settime(timer_id, 0, &value, old_value);
}

static int create_pulse_timer_on_connection(int coid, clockid_t clock_id, int code,
                                            int value, int priority, timer_t *timer_id)
{
    struct sigevent event;
    SIGEV_PULSE_INIT(&event, coid, priority, code, value);
    return timer_create(clock_id, &event, timer_id);
}

static pid_t start_spinner(int *start_fd)
{
    int gate[2];
    pid_t pid;

    if (pipe(gate) != 0) {
        return -1;
    }
    pid = fork();
    if (pid == -1) {
        (void)close(gate[0]);
        (void)close(gate[1]);
        return -1;
    }
    if (pid == 0) {
        char byte;
        volatile uint64_t spin = 0;
        (void)close(gate[1]);
        if (read(gate[0], &byte, 1) != 1) {
            _exit(2);
        }
        (void)close(gate[0]);
        for (;;) {
            spin++;
        }
    }
    (void)close(gate[0]);
    *start_fd = gate[1];
    return pid;
}

static int start_worker(int fd)
{
    const char byte = 'S';
    ssize_t written = write(fd, &byte, 1);
    int saved_errno = errno;
    (void)close(fd);
    errno = saved_errno;
    return written == 1 ? 0 : -1;
}

static int parse_int(const char *text, int minimum, int maximum, int *out)
{
    char *end = NULL;
    long value;

    errno = 0;
    value = strtol(text, &end, 10);
    if (errno != 0 || end == text || *end != '\0' || value < minimum || value > maximum) {
        return -1;
    }
    *out = (int)value;
    return 0;
}

static int parse_options(int argc, char **argv, struct options *out)
{
    int i;

    out->mode = NULL;
    out->trials = 40;
    out->budget_ms = 10;
    out->control_ms = 10;
    out->rearm = 1;
    for (i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--mode") == 0 && i + 1 < argc) {
            out->mode = argv[++i];
        } else if (strcmp(argv[i], "--trials") == 0 && i + 1 < argc) {
            if (parse_int(argv[++i], 1, MAX_TRIALS, &out->trials) != 0) {
                return -1;
            }
        } else if (strcmp(argv[i], "--budget-ms") == 0 && i + 1 < argc) {
            if (parse_int(argv[++i], 1, 1000, &out->budget_ms) != 0) {
                return -1;
            }
        } else if (strcmp(argv[i], "--control-ms") == 0 && i + 1 < argc) {
            if (parse_int(argv[++i], 1, 1000, &out->control_ms) != 0) {
                return -1;
            }
        } else if (strcmp(argv[i], "--rearm") == 0 && i + 1 < argc) {
            const char *value = argv[++i];
            if (strcmp(value, "yes") == 0) {
                out->rearm = 1;
            } else if (strcmp(value, "no") == 0) {
                out->rearm = 0;
            } else {
                return -1;
            }
        } else {
            return -1;
        }
    }
    if (out->mode == NULL ||
        (strcmp(out->mode, "idle") != 0 && strcmp(out->mode, "busy") != 0)) {
        return -1;
    }
    return 0;
}

static void print_event(const char *event, const struct options *opt, int trial,
                        int generation, const struct clocks *clocks, int extra_a,
                        int extra_b, int64_t extra_ns)
{
    printf("EVENT,%s,%s,%d,%d,%d,%" PRId64 ",%" PRId64 ",%d,%d,%" PRId64 "\n",
           event, opt->mode, opt->control_ms, trial, generation, clocks->mono_ns,
           clocks->cpu_ns, extra_a, extra_b, extra_ns);
}

static int run_trial(const struct options *opt, int trial, int chid, int coid,
                     int pulse_priority)
{
    int target_gate = -1;
    int load_gate = -1;
    int rearm_rc = -999;
    int rearm_errno = 0;
    int expstatus = -999;
    int expstatus_errno = 0;
    int pulse_expstatus = -999;
    int pulse_expstatus_errno = 0;
    int cpu_pulses_received = 0;
    int generation = 1;
    int status_generation = 1;
    int control_seen = 0;
    int64_t cpu0;
    int64_t initial_deadline;
    int64_t cpu_before_rearm = -1;
    int64_t active_deadline;
    int64_t control_mono = -1;
    int64_t pulse_mono = -1;
    int64_t pulse_cpu = -1;
    int64_t rearm_old_ns = -1;
    clockid_t cpu_clock;
    pid_t target_pid = -1;
    pid_t load_pid = -1;
    timer_t cpu_timer;
    timer_t mono_timer;
    struct itimerspec old_value;
    struct itimerspec rearm_value;
    struct clocks clocks;
    struct clocks control_clocks;
    struct clocks pre_rearm_clocks;
    struct _pulse pulse;
    struct sigaction action;
    int result = -1;

    target_pid = start_spinner(&target_gate);
    if (target_pid == -1) {
        perror("fork target");
        goto cleanup;
    }
    if (strcmp(opt->mode, "busy") == 0) {
        load_pid = start_spinner(&load_gate);
        if (load_pid == -1) {
            perror("fork load");
            goto cleanup;
        }
    }
    if (clock_getcpuclockid(target_pid, &cpu_clock) != 0) {
        perror("clock_getcpuclockid");
        goto cleanup;
    }
    cpu0 = clock_ns(cpu_clock);
    if (cpu0 < 0) {
        perror("clock_gettime target cpu");
        goto cleanup;
    }
    initial_deadline = cpu0 + (int64_t)opt->budget_ms * INT64_C(1000000);
    active_deadline = initial_deadline;

    if (create_pulse_timer_on_connection(coid, cpu_clock, CPU_PULSE_CODE,
                                         CPU_PULSE_TAG, pulse_priority, &cpu_timer) != 0) {
        perror("timer_create cpu");
        goto cleanup;
    }
    if (create_pulse_timer_on_connection(coid, CLOCK_MONOTONIC, MONO_PULSE_CODE,
                                         MONO_PULSE_TAG, pulse_priority + 1,
                                         &mono_timer) != 0) {
        perror("timer_create monotonic");
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }

    if (read_clocks(cpu_clock, &clocks) != 0) {
        perror("clock_gettime before arm");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    print_event("CPU_ARM_ENTRY", opt, trial, generation, &clocks, 0, 0, initial_deadline);
    memset(&old_value, 0, sizeof old_value);
    errno = 0;
    if (arm_timer(cpu_timer, (int64_t)opt->budget_ms * INT64_C(1000000),
                  &old_value) != 0) {
        perror("timer_settime cpu initial");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    rearm_old_ns = (int64_t)old_value.it_value.tv_sec * INT64_C(1000000000) +
                   old_value.it_value.tv_nsec;
    if (read_clocks(cpu_clock, &clocks) != 0) {
        perror("clock_gettime after cpu arm");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    print_event("CPU_ARM_RETURN", opt, trial, generation, &clocks, 0, 0, rearm_old_ns);

    if (read_clocks(cpu_clock, &clocks) != 0) {
        perror("clock_gettime before control arm");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    print_event("MONO_ARM_ENTRY", opt, trial, generation, &clocks, 0, 0,
                (int64_t)opt->control_ms * INT64_C(1000000));
    errno = 0;
    if (arm_timer(mono_timer, (int64_t)opt->control_ms * INT64_C(1000000),
                  NULL) != 0) {
        perror("timer_settime monotonic");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    if (read_clocks(cpu_clock, &clocks) != 0) {
        perror("clock_gettime after control arm");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    print_event("MONO_ARM_RETURN", opt, trial, generation, &clocks, 0, 0, 0);

    if (start_worker(target_gate) != 0) {
        target_gate = -1;
        perror("start target");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    target_gate = -1;
    if (load_gate >= 0) {
        if (start_worker(load_gate) != 0) {
            load_gate = -1;
            perror("start load");
            (void)timer_delete(mono_timer);
            (void)timer_delete(cpu_timer);
            goto cleanup;
        }
        load_gate = -1;
    }

    memset(&action, 0, sizeof action);
    action.sa_handler = on_alarm;
    (void)sigemptyset(&action.sa_mask);
    if (sigaction(SIGALRM, &action, NULL) != 0) {
        perror("sigaction");
        (void)timer_delete(mono_timer);
        (void)timer_delete(cpu_timer);
        goto cleanup;
    }
    g_timed_out = 0;
    (void)alarm(WATCHDOG_SECONDS);
    while (cpu_pulses_received == 0 && !g_timed_out) {
        int rc = MsgReceivePulse(chid, &pulse, sizeof pulse, NULL);
        if (rc == -1) {
            if (errno == EINTR) {
                continue;
            }
            perror("MsgReceivePulse");
            break;
        }
        if (read_clocks(cpu_clock, &clocks) != 0) {
            perror("clock_gettime pulse receive");
            break;
        }
        if (pulse.code == MONO_PULSE_CODE && pulse.value.sival_int == MONO_PULSE_TAG) {
            control_seen = 1;
            control_clocks = clocks;
            control_mono = control_clocks.mono_ns;
            if (read_clocks(cpu_clock, &pre_rearm_clocks) != 0) {
                perror("clock_gettime before expiry status");
                break;
            }
            cpu_before_rearm = pre_rearm_clocks.cpu_ns;
            status_generation = generation;
            memset(&old_value, 0, sizeof old_value);
            memset(&rearm_value, 0, sizeof rearm_value);
            rearm_value.it_value = ns_to_timespec(
                (int64_t)opt->budget_ms * INT64_C(1000000));
            errno = 0;
            expstatus = timer_getexpstatus(cpu_timer);
            expstatus_errno = errno;
            if (opt->rearm) {
                generation++;
                errno = 0;
                rearm_rc = timer_settime(cpu_timer, 0, &rearm_value, &old_value);
                rearm_errno = errno;
                rearm_old_ns = (int64_t)old_value.it_value.tv_sec *
                               INT64_C(1000000000) + old_value.it_value.tv_nsec;
                active_deadline = cpu_before_rearm +
                                  (int64_t)opt->budget_ms * INT64_C(1000000);
                if (read_clocks(cpu_clock, &clocks) != 0) {
                    perror("clock_gettime after rearm");
                    break;
                }
            }
            print_event("CONTROL_RX", opt, trial, status_generation, &control_clocks,
                        1, pulse.value.sival_int,
                        control_clocks.cpu_ns - initial_deadline);
            print_event(opt->rearm ? "EXPSTATUS_PRE_REARM" : "EXPSTATUS_AT_CONTROL",
                        opt, trial, status_generation, &pre_rearm_clocks, expstatus,
                        expstatus_errno, cpu_before_rearm - initial_deadline);
            if (opt->rearm) {
                print_event("CPU_REARM_RETURN", opt, trial, generation, &clocks,
                            rearm_rc, rearm_errno, rearm_old_ns);
            }
        } else if (pulse.code == CPU_PULSE_CODE &&
                   pulse.value.sival_int == CPU_PULSE_TAG) {
            ++cpu_pulses_received;
            pulse_mono = clocks.mono_ns;
            pulse_cpu = clocks.cpu_ns;
            errno = 0;
            pulse_expstatus = timer_getexpstatus(cpu_timer);
            pulse_expstatus_errno = errno;
            print_event("CPU_PULSE_RX", opt, trial, generation, &clocks,
                        pulse_expstatus, pulse_expstatus_errno,
                        pulse_cpu - active_deadline);
        } else {
            print_event("OTHER_PULSE", opt, trial, generation, &clocks,
                        1, pulse.value.sival_int, pulse.code);
        }
    }
    (void)alarm(0);
    if (cpu_pulses_received == 0) {
        printf("SAMPLE,%s,%d,%d,%d,%d,%d,%d,%d,timeout,%d\n",
               opt->mode, opt->control_ms, opt->budget_ms, trial, opt->rearm,
               generation, expstatus, expstatus_errno, control_seen);
        goto cleanup_timers;
    }
    printf("SAMPLE,%s,%d,%d,%d,%d,%d,%d,%d,ok,%d,%d,%" PRId64 ",%" PRId64
           ",%" PRId64 ",%" PRId64 ",%" PRId64 ",%" PRId64 "\n",
           opt->mode, opt->control_ms, opt->budget_ms, trial, opt->rearm,
           generation, expstatus, expstatus_errno, control_seen,
           cpu_pulses_received, pulse_cpu - initial_deadline,
           pulse_cpu - active_deadline, control_mono, pulse_mono,
           pulse_mono - control_mono, pulse_cpu);
    result = 0;

cleanup_timers:
    (void)timer_delete(mono_timer);
    (void)timer_delete(cpu_timer);
cleanup:
    if (target_gate >= 0) {
        (void)close(target_gate);
    }
    if (load_gate >= 0) {
        (void)close(load_gate);
    }
    if (target_pid > 0) {
        (void)kill(target_pid, SIGKILL);
        (void)waitpid(target_pid, NULL, 0);
    }
    if (load_pid > 0) {
        (void)kill(load_pid, SIGKILL);
        (void)waitpid(load_pid, NULL, 0);
    }
    return result;
}

int main(int argc, char **argv)
{
    struct options opt;
    struct sigaction action;
    struct sched_param sched_param;
    int chid;
    int coid;
    int pulse_priority;
    int receiver_policy;
    int trial;
    int failed = 0;

    if (parse_options(argc, argv, &opt) != 0) {
        fprintf(stderr,
                "usage: %s --mode idle|busy --trials N --budget-ms N "
                "--control-ms N --rearm yes|no\n", argv[0]);
        return 2;
    }
    memset(&action, 0, sizeof action);
    action.sa_handler = SIG_DFL;
    (void)sigemptyset(&action.sa_mask);
    (void)sigaction(SIGALRM, &action, NULL);
    chid = ChannelCreate(_NTO_CHF_PRIVATE);
    if (chid == -1) {
        perror("ChannelCreate");
        return 1;
    }
    coid = ConnectAttach(0, 0, chid, _NTO_SIDE_CHANNEL, _NTO_COF_CLOEXEC);
    if (coid == -1) {
        perror("ConnectAttach");
        (void)ChannelDestroy(chid);
        return 1;
    }
    pulse_priority = sched_get_priority_max(SCHED_FIFO);
    if (pulse_priority < 1) {
        perror("sched_get_priority_max");
        (void)ConnectDetach(coid);
        (void)ChannelDestroy(chid);
        return 1;
    }
    --pulse_priority;
    memset(&sched_param, 0, sizeof sched_param);
    receiver_policy = SchedGet(0, 0, &sched_param);
    if (receiver_policy == -1) {
        perror("SchedGet");
        (void)ConnectDetach(coid);
        (void)ChannelDestroy(chid);
        return 1;
    }
    printf("HEADER,format=timer_rearm_probe_v1,pid=%ld,mode=%s,trials=%d,budget_ms=%d,"
           "control_ms=%d,rearm=%d,receiver_prio=%d,control_pulse_prio=%d,"
           "cpu_pulse_prio=%d,cpu_pulse_value_static=0x43505531,"
           "arm_generation_in_pulse=unavailable\n",
           (long)getpid(), opt.mode, opt.trials, opt.budget_ms, opt.control_ms,
           opt.rearm, receiver_policy, pulse_priority + 1,
           pulse_priority);
    printf("SAMPLE_HEADER,mode,control_ms,budget_ms,trial,rearm,current_generation,"
    "pre_rearm_expstatus,pre_rearm_errno,status,control_seen,"
    "cpu_pulse_records_received,"
           "overshoot_from_initial_ns,overshoot_from_active_arm_ns,control_mono_ns,"
           "pulse_mono_ns,control_to_pulse_ns,pulse_cpu_ns\n");
    for (trial = 0; trial < opt.trials; ++trial) {
        if (run_trial(&opt, trial, chid, coid, pulse_priority) != 0) {
            ++failed;
        }
    }
    (void)ConnectDetach(coid);
    (void)ChannelDestroy(chid);
    return failed == 0 ? 0 : 1;
}
