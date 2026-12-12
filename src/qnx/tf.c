/* tf: command-line client for timefenced (the nodes under /dev/timefence).
 *
 *   tf create <name> <pct> <window> [adaptive|hard]    e.g. tf create web 20 100ms
 *   tf modify <name> [budget=<pct>] [window=<dur>] [mode=adaptive|hard]
 *   tf mode   <name> adaptive|hard
 *   tf join   <name> <pid>
 *   tf remove <name>
 *   tf show   [name]
 *   tf events [--follow] [--max-seconds N]
 *   tf run    <name> -- <command> [args...]      start <command> held, enrol it, then release it
 *   tf status
 * Control commands need root (ctl is 0600). show/events/status work for any user.
 * Every argument is validated against a conservative character set before it is placed in a control line, so an
 * argument can never add tokens of its own. */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define CTL "/dev/timefence/ctl"
#define PARTS "/dev/timefence/partitions"
#define EVENTS "/dev/timefence/events"

static int safe_arg(const char *s)
{
    if (s == NULL || *s == '\0' || strlen(s) > 64) {
        return 0;
    }
    for (; *s != '\0'; s++) {
        char c = *s;
        int ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' ||
                 c == '-' || c == '.' || c == '%' || c == '=';
        if (!ok) {
            return 0;
        }
    }
    return 1;
}

static int is_pid(const char *s)
{
    if (s == NULL || *s == '\0' || strlen(s) > 9) {
        return 0;
    }
    for (; *s != '\0'; s++) {
        if (*s < '0' || *s > '9') {
            return 0;
        }
    }
    return 1;
}

/* Sends one line, prints the daemon's one-line reply. Returns 0 on success, 1 on a refused command, 2 on I/O error. */
static int send_cmd(const char *line)
{
    int fd = open(CTL, O_RDWR);
    if (fd == -1) {
        fprintf(stderr, "tf: cannot open %s: %s (is timefenced running, and are you root?)\n", CTL, strerror(errno));
        return 2;
    }
    size_t n = strlen(line);
    ssize_t w = write(fd, line, n);
    int werr = errno;
    char reply[256];
    ssize_t r = read(fd, reply, sizeof reply - 1);
    if (r > 0) {
        reply[r] = '\0';
        fputs(reply, w == (ssize_t)n ? stdout : stderr);
    }
    close(fd);
    if (w != (ssize_t)n) {
        fprintf(stderr, "tf: command refused: %s\n", strerror(werr));
        return 1;
    }
    return 0;
}

static int dump(const char *path, const char *filter)
{
    int fd = open(path, O_RDONLY);
    if (fd == -1) {
        fprintf(stderr, "tf: cannot open %s: %s (is timefenced running?)\n", path, strerror(errno));
        return 2;
    }
    char buf[8192];
    ssize_t r;
    size_t flen = filter != NULL ? strlen(filter) : 0;
    int shown = 0;
    while ((r = read(fd, buf, sizeof buf - 1)) > 0) {
        buf[r] = '\0';
        for (char *line = buf; *line != '\0';) {
            char *nl = strchr(line, '\n');
            if (nl != NULL) {
                *nl = '\0';
            }
            if (filter == NULL || (strncmp(line, filter, flen) == 0 && line[flen] == ' ')) {
                puts(line);
                shown++;
            }
            if (nl == NULL) {
                break;
            }
            line = nl + 1;
        }
    }
    close(fd);
    if (filter != NULL && shown == 0) {
        fprintf(stderr, "tf: no partition named %s\n", filter);
        return 1;
    }
    return 0;
}

static int cmd_events(int argc, char **argv)
{
    int follow = 0, max_s = 0;
    for (int i = 0; i < argc; i++) {
        if (strcmp(argv[i], "--follow") == 0) {
            follow = 1;
        } else if (strcmp(argv[i], "--max-seconds") == 0 && i + 1 < argc && is_pid(argv[i + 1])) {
            max_s = atoi(argv[++i]);
        } else {
            fprintf(stderr, "tf events: unknown argument %s\n", argv[i]);
            return 2;
        }
    }
    int fd = open(EVENTS, O_RDONLY);
    if (fd == -1) {
        fprintf(stderr, "tf: cannot open %s: %s\n", EVENTS, strerror(errno));
        return 2;
    }
    time_t t0 = time(NULL);
    for (;;) {
        char buf[8192];
        ssize_t r = read(fd, buf, sizeof buf - 1);
        if (r > 0) {
            buf[r] = '\0';
            fputs(buf, stdout);
            fflush(stdout);
            continue;
        }
        if (r < 0) {
            fprintf(stderr, "tf: read: %s\n", strerror(errno));
            close(fd);
            return 2;
        }
        if (!follow || (max_s > 0 && time(NULL) - t0 >= max_s)) {
            break;
        }
        struct timespec d = { 0, 100 * 1000 * 1000 };
        nanosleep(&d, NULL);
    }
    close(fd);
    return 0;
}

/* The command is spawned HELD (spawn with SPAWN_HOLD): the new image is loaded but does not run until SIGCONT, so it has used
 * no CPU when it is enrolled, and enrolment happens AFTER exec (a CPU-time timer created before exec does not survive
 * it: observed on 8.0, results/qnx-gate/2026-12-10_product_rc1). If enrolment fails the held process is killed and the
 * command never runs. */
extern char **environ;

static int cmd_run(const char *name, char **cmdv)
{
    pid_t pid;
    struct inheritance inh;
    memset(&inh, 0, sizeof inh);
    inh.flags = SPAWN_HOLD; /* posix_spawnattr_setflags(POSIX_SPAWN_HOLD) is rejected with EINVAL on 8.0.0 (holdprobe.log) */
    errno = 0;
    pid = spawnp(cmdv[0], 0, NULL, &inh, cmdv, environ);
    int rc = pid > 0 ? 0 : (errno != 0 ? errno : EINVAL);
    if (rc != 0) {
        fprintf(stderr, "tf run: cannot start %s: %s\n", cmdv[0], strerror(rc));
        return 2;
    }
    char line[96];
    snprintf(line, sizeof line, "join %s pid=%d", name, (int)pid);
    rc = send_cmd(line);
    if (rc != 0) {
        kill(pid, SIGKILL);
        waitpid(pid, NULL, 0);
        fprintf(stderr, "tf run: not started (enrolment failed)\n");
        return rc;
    }
    if (kill(pid, SIGCONT) != 0) {
        fprintf(stderr, "tf run: cannot release the held process: %s\n", strerror(errno));
        kill(pid, SIGKILL);
        waitpid(pid, NULL, 0);
        return 2;
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    return WIFSIGNALED(status) ? 128 + WTERMSIG(status) : 2;
}

static void usage(void)
{
    fputs("usage: tf create <name> <pct> <window> [adaptive|hard] | modify <name> [budget=..] [window=..] [mode=..]\n"
          "       tf mode <name> adaptive|hard | join <name> <pid> | remove <name> | show [name]\n"
          "       tf events [--follow] [--max-seconds N] | run <name> -- <command> [args...] | status\n",
          stderr);
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        usage();
        return 2;
    }
    const char *c = argv[1];
    char line[200];
    if (strcmp(c, "status") == 0) {
        int fd = open(CTL, O_RDONLY);
        if (fd == -1 && errno != EACCES) {
            printf("timefenced: not running (%s: %s)\n", CTL, strerror(errno));
            return 1;
        }
        if (fd != -1) {
            close(fd);
        }
        puts("timefenced: running");
        return dump(PARTS, NULL);
    }
    if (strcmp(c, "show") == 0) {
        if (argc > 3 || (argc == 3 && !safe_arg(argv[2]))) {
            usage();
            return 2;
        }
        return dump(PARTS, argc == 3 ? argv[2] : NULL);
    }
    if (strcmp(c, "events") == 0) {
        return cmd_events(argc - 2, argv + 2);
    }
    if (strcmp(c, "create") == 0 && (argc == 5 || argc == 6)) {
        if (!safe_arg(argv[2]) || !safe_arg(argv[3]) || !safe_arg(argv[4]) ||
            (argc == 6 && strcmp(argv[5], "adaptive") != 0 && strcmp(argv[5], "hard") != 0)) {
            usage();
            return 2;
        }
        snprintf(line, sizeof line, "create %s budget=%s window=%s%s%s", argv[2], argv[3], argv[4],
                 argc == 6 ? " mode=" : "", argc == 6 ? argv[5] : "");
        return send_cmd(line);
    }
    if (strcmp(c, "modify") == 0 && argc >= 4 && argc <= 6) {
        int n = snprintf(line, sizeof line, "modify");
        for (int i = 2; i < argc; i++) {
            if (!safe_arg(argv[i]) || (i > 2 && strchr(argv[i], '=') == NULL)) {
                usage();
                return 2;
            }
            n += snprintf(line + n, sizeof line - (size_t)n, " %s", argv[i]);
        }
        return send_cmd(line);
    }
    if (strcmp(c, "mode") == 0 && argc == 4 && safe_arg(argv[2]) &&
        (strcmp(argv[3], "adaptive") == 0 || strcmp(argv[3], "hard") == 0)) {
        snprintf(line, sizeof line, "modify %s mode=%s", argv[2], argv[3]);
        return send_cmd(line);
    }
    if (strcmp(c, "join") == 0 && argc == 4 && safe_arg(argv[2]) && is_pid(argv[3])) {
        snprintf(line, sizeof line, "join %s pid=%s", argv[2], argv[3]);
        return send_cmd(line);
    }
    if (strcmp(c, "remove") == 0 && argc == 3 && safe_arg(argv[2])) {
        snprintf(line, sizeof line, "remove %s", argv[2]);
        return send_cmd(line);
    }
    if (strcmp(c, "run") == 0 && argc >= 5 && safe_arg(argv[2]) && strcmp(argv[3], "--") == 0) {
        return cmd_run(argv[2], argv + 4);
    }
    usage();
    return 2;
}
