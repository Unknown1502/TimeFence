#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <time.h>

#include <sys/neutrino.h>

static int print_resolution(clockid_t clock_id, const char *name)
{
    struct timespec resolution;

    if (clock_getres(clock_id, &resolution) != 0) {
        perror(name);
        return -1;
    }

    printf("%s_sec=%ld %s_nsec=%ld\n", name, (long)resolution.tv_sec, name,
        (long)resolution.tv_nsec);
    return 0;
}

int main(void)
{
    struct _clockperiod period;
    int failed = 0;

    if (print_resolution(CLOCK_MONOTONIC, "CLOCK_MONOTONIC") != 0) {
        failed = 1;
    }
    if (print_resolution(CLOCK_REALTIME, "CLOCK_REALTIME") != 0) {
        failed = 1;
    }

    errno = 0;
    if (ClockPeriod(CLOCK_REALTIME, NULL, &period, 0) == -1) {
        perror("ClockPeriod(CLOCK_REALTIME, query)");
        failed = 1;
    } else {
        printf("ClockPeriod_CLOCK_REALTIME_nsec=%u "
            "ClockPeriod_CLOCK_REALTIME_fract=%d\n",
            (unsigned)period.nsec, (int)period.fract);
    }

    return failed ? 1 : 0;
}
