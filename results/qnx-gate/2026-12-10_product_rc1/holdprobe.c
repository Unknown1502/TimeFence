/* Diagnostic: how do we start a process held (not running) on QNX 8.0.0? */
#define _QNX_SOURCE
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
extern char **environ;
static void state(pid_t p)
{
    char c[64];
    snprintf(c, sizeof c, "pidin -p %d 2>&1 | tail -1", (int)p);
    system(c);
}
int main(void)
{
    char *argv[] = { "/proc/boot/sleep", "1", NULL };
    posix_spawnattr_t at;
    int rc = posix_spawnattr_init(&at);
    printf("posix_spawnattr_init rc=%d\n", rc);
    rc = posix_spawnattr_setflags(&at, POSIX_SPAWN_HOLD);
    printf("posix_spawnattr_setflags(HOLD) rc=%d (%s) flag=0x%x\n", rc, strerror(rc), POSIX_SPAWN_HOLD);
    pid_t pid = 0;
    if (rc == 0) {
        rc = posix_spawn(&pid, argv[0], NULL, &at, argv, environ);
        printf("posix_spawn(HOLD) rc=%d pid=%d\n", rc, (int)pid);
        if (rc == 0) { state(pid); kill(pid, SIGCONT); struct timespec t = {0, 200000000}; nanosleep(&t, NULL); state(pid); waitpid(pid, NULL, 0); }
    }
    struct inheritance inh;
    memset(&inh, 0, sizeof inh);
    inh.flags = SPAWN_HOLD;
    errno = 0;
    pid = spawn(argv[0], 0, NULL, &inh, argv, environ);
    printf("spawn(SPAWN_HOLD) pid=%d errno=%d (%s)\n", (int)pid, errno, strerror(errno));
    if (pid > 0) { state(pid); kill(pid, SIGCONT); struct timespec t = {0, 200000000}; nanosleep(&t, NULL); state(pid); waitpid(pid, NULL, 0); }
    return 0;
}
