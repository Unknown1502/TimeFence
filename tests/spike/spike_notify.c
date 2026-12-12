/* Spike D: process create/death notifications from the process manager.
 *
 * Usage: spike_notify            (spawns itself with --child as the probe child)
 *   D1 MsgRegisterEvent(SYSMGR_COID) + procmgr_event_notify_add for CREATE and DEATH
 *   D2 spawning a child yields a CREATE and a DEATH pulse carrying the child's pid
 *   D3 after procmgr_event_notify_delete, a second child yields no pulse within 1 s
 * Pattern follows the procmgr_event_notify_add() example in the QNX 8.0 C Library Reference.
 * STATUS: written against QNX 8.0 docs. NOT YET COMPILED OR RUN on QNX.
 *
 * Added to the planned tests/spike set because the gate needs evidence for notifications
 * (prompt §3 Spike D); see docs/DEVELOPMENT_LOG.md.
 */
#include <spawn.h>
#include <stdlib.h>
#include <sys/neutrino.h>
#include <sys/procmgr.h>
#include <sys/wait.h>

#include "spike_common.h"

#define CODE_CREATE   (_PULSE_CODE_MINAVAIL + 1)
#define CODE_DEATH    (_PULSE_CODE_MINAVAIL + 2)
#define CODE_WATCHDOG (_PULSE_CODE_MINAVAIL + 3)

extern char **environ;

static int g_chid = -1, g_coid = -1;
static timer_t g_wd;

static int register_notify(unsigned flags, int code, int *handle)
{
    struct sigevent ev;
    SIGEV_PULSE_INIT(&ev, g_coid, SIGEV_PULSE_PRIO_INHERIT, code, 0);
    SIGEV_MAKE_UPDATEABLE(&ev); /* so the kernel puts the pid in sigev_value */
    if (MsgRegisterEvent(&ev, SYSMGR_COID) != 0) {
        printf("MsgRegisterEvent(code %d) failed errno=%d (%s)\n", code, errno, strerror(errno));
        return -1;
    }
    *handle = procmgr_event_notify_add(flags, &ev);
    if (*handle == -1) {
        printf("procmgr_event_notify_add(0x%x) failed errno=%d (%s)\n", flags, errno, strerror(errno));
        return -1;
    }
    return 0;
}

static int spawn_child(const char *self, pid_t *pid)
{
    char *const args[] = { (char *)self, "--child", NULL };
    int rc = posix_spawn(pid, self, NULL, NULL, args, environ);
    if (rc != 0) {
        printf("posix_spawn(%s) failed rc=%d (%s)\n", self, rc, strerror(rc));
    }
    return rc;
}

/* Collect pulses for window_ns; count those matching pid. Unrelated system pids are counted separately. */
static void collect(int64_t window_ns, pid_t pid, int *create_hits, int *death_hits, int *other)
{
    struct itimerspec it;
    memset(&it, 0, sizeof it);
    it.it_value = sp_ns_ts(window_ns);
    int64_t deadline = sp_clock_ns(CLOCK_MONOTONIC) + window_ns;
    if (timer_settime(g_wd, 0, &it, NULL) != 0) {
        printf("watchdog timer_settime failed errno=%d (%s)\n", errno, strerror(errno));
        return;
    }
    for (;;) {
        struct _pulse p;
        if (MsgReceivePulse(g_chid, &p, sizeof p, NULL) == -1) {
            if (errno == EINTR) {
                continue;
            }
            printf("MsgReceivePulse failed errno=%d (%s)\n", errno, strerror(errno));
            return;
        }
        int64_t now = sp_clock_ns(CLOCK_MONOTONIC);
        if (p.code == CODE_WATCHDOG) {
            if (now >= deadline) {
                return;
            }
            continue; /* stale watchdog from an earlier window */
        }
        pid_t who = (pid_t)p.value.sival_int;
        printf("CSV,spike_notify,%s,%d,%lld\n", p.code == CODE_CREATE ? "create" : "death", (int)who,
               (long long)now);
        if (who != pid) {
            (*other)++;
        } else if (p.code == CODE_CREATE) {
            (*create_hits)++;
        } else if (p.code == CODE_DEATH) {
            (*death_hits)++;
        }
    }
}

int main(int argc, char **argv)
{
    if (argc > 1 && strcmp(argv[1], "--child") == 0) {
        sp_sleep_ns(100000000LL);
        return 0;
    }
    sp_print_env("spike_notify");

    g_chid = ChannelCreate(_NTO_CHF_PRIVATE);
    g_coid = g_chid == -1 ? -1 : ConnectAttach(0, 0, g_chid, _NTO_SIDE_CHANNEL, _NTO_COF_CLOEXEC);
    if (g_coid == -1) {
        printf("channel setup failed errno=%d (%s)\n", errno, strerror(errno));
        return 1;
    }
    struct sigevent wd;
    SIGEV_PULSE_INIT(&wd, g_coid, SIGEV_PULSE_PRIO_INHERIT, CODE_WATCHDOG, 0);
    if (timer_create(CLOCK_MONOTONIC, &wd, &g_wd) != 0) {
        printf("watchdog timer_create failed errno=%d (%s)\n", errno, strerror(errno));
        return 1;
    }

    /* D1 */
    int hc = -1, hd = -1;
    int d1 = register_notify(PROCMGR_EVENT_PROCESS_CREATE, CODE_CREATE, &hc) == 0 &&
             register_notify(PROCMGR_EVENT_PROCESS_DEATH, CODE_DEATH, &hd) == 0;
    SP_RESULT("D1", d1, "create_handle=%d death_handle=%d", hc, hd);
    if (!d1) {
        return 1;
    }

    /* D2 */
    printf("CSV,spike_notify,event,pid,mono_ns\n");
    pid_t child;
    int creates = 0, deaths = 0, other = 0;
    if (spawn_child(argv[0], &child) != 0) {
        return 1;
    }
    collect(2 * NS_PER_S, child, &creates, &deaths, &other);
    int status;
    (void)waitpid(child, &status, 0);
    SP_RESULT("D2", creates == 1 && deaths == 1, "child=%d create_pulses=%d death_pulses=%d unrelated=%d",
              (int)child, creates, deaths, other);

    /* D3 */
    int del_c = procmgr_event_notify_delete(hc);
    int del_d = procmgr_event_notify_delete(hd);
    pid_t child2;
    int c2 = 0, d2 = 0, o2 = 0;
    if (spawn_child(argv[0], &child2) != 0) {
        return 1;
    }
    collect(NS_PER_S, child2, &c2, &d2, &o2);
    (void)waitpid(child2, &status, 0);
    SP_RESULT("D3", del_c != -1 && del_d != -1 && c2 + d2 + o2 == 0,
              "after delete (rc %d,%d): child=%d pulses create=%d death=%d unrelated=%d", del_c, del_d,
              (int)child2, c2, d2, o2);

    (void)timer_delete(g_wd);
    return 0;
}
