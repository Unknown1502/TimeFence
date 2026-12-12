/* Host test for p2_core.h (pure logic only; says nothing about QNX behaviour). */
#include <stdio.h>

#include "p2_core.h"

static int g_checks, g_fail;
#define CHECK(c)                                                                                   \
    do {                                                                                           \
        g_checks++;                                                                                \
        if (!(c)) {                                                                                \
            g_fail++;                                                                              \
            printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c);                                    \
        }                                                                                          \
    } while (0)

static int run(const char *line, p2_cfg_t *c, char *err)
{
    static char buf[512];
    char *argv[32];
    int argc = 0;
    snprintf(buf, sizeof buf, "timer_probe2 %s", line);
    for (char *t = strtok(buf, " "); t != NULL && argc < 31; t = strtok(NULL, " ")) {
        argv[argc++] = t;
    }
    argv[argc] = NULL;
    err[0] = '\0';
    return p2_parse(argc, argv, c, err, 160);
}

int main(void)
{
    p2_cfg_t c;
    char err[160];

    /* valid configurations */
    CHECK(run("--probe mono --label a1", &c, err) == 0);
    CHECK(c.probe == P2_MONO && c.load == P2_LOAD_IDLE && c.spinner_cpu == -1 && c.receiver_cpu == -1 && c.limit_s == 60 && !c.exits);
    CHECK(strcmp(c.label, "a1") == 0);
    CHECK(run("--probe cpu-xproc --load spin --label x --limit 90", &c, err) == 0 && c.probe == P2_CPU_XPROC && c.limit_s == 90);
    CHECK(run("--probe mono-hrt --allow-hrt --label h", &c, err) == 0 && c.probe == P2_MONO_HRT && c.allow_hrt == 1);
    CHECK(run("--probe mono --load spin --spinner-cpu 1 --receiver-cpu 0 --label p3 --limit 20", &c, err) == 0);
    CHECK(c.spinner_cpu == 1 && c.receiver_cpu == 0 && c.limit_s == 20);
    CHECK(run("--probe mono --load spin --exits --label e", &c, err) == 0 && c.exits == 1);
    CHECK(run("--probe mono --limit 600 --label z", &c, err) == 0 && c.limit_s == 600);
    CHECK(run("--probe mono --receiver-cpu 7 --label z", &c, err) == 0 && c.receiver_cpu == 7);

    /* required options */
    CHECK(run("--label a", &c, err) != 0 && strstr(err, "--probe") != NULL);
    CHECK(run("--probe mono", &c, err) != 0 && strstr(err, "--label") != NULL);
    CHECK(run("", &c, err) != 0);

    /* bounds: limit */
    CHECK(run("--probe mono --label a --limit 19", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit 601", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit 0", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit -5", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit 60x", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit", &c, err) != 0);

    /* bounds: cpu numbers */
    CHECK(run("--probe mono --label a --receiver-cpu 8", &c, err) != 0);
    CHECK(run("--probe mono --label a --receiver-cpu -1", &c, err) != 0);
    CHECK(run("--probe mono --load spin --label a --spinner-cpu 8", &c, err) != 0);
    CHECK(run("--probe mono --load spin --label a --spinner-cpu x", &c, err) != 0);

    /* label rules */
    CHECK(run("--probe mono --label a/b", &c, err) != 0);
    CHECK(run("--probe mono --label a;b", &c, err) != 0);
    CHECK(run("--probe mono --label ../x", &c, err) != 0);
    {
        char longl[80];
        memset(longl, 'a', 48);
        longl[48] = '\0';
        char line[200];
        snprintf(line, sizeof line, "--probe mono --label %s", longl);
        CHECK(run(line, &c, err) != 0);
        longl[47] = '\0';
        snprintf(line, sizeof line, "--probe mono --label %s", longl);
        CHECK(run(line, &c, err) == 0);
    }
    CHECK(p2_label_ok("ok_label-1"));
    CHECK(p2_label_ok("AZaz09"));        /* both ends of every accepted range */
    CHECK(p2_label_ok("A") && p2_label_ok("Z") && p2_label_ok("a") && p2_label_ok("z") && p2_label_ok("0") && p2_label_ok("9"));
    CHECK(p2_label_ok("_") && p2_label_ok("-"));
    CHECK(!p2_label_ok("a.b"));          /* a dot would allow "..", extensions and hidden files in a path component */
    CHECK(!p2_label_ok("a@b") && !p2_label_ok("a[b") && !p2_label_ok("a{b") && !p2_label_ok("a:b") && !p2_label_ok("a/b"));  /* chars adjacent to the ranges */
    CHECK(!p2_label_ok(""));
    CHECK(!p2_label_ok(NULL));
    CHECK(!p2_label_ok("sp ace"));

    /* unknown and duplicate options */
    CHECK(run("--probe nope --label a", &c, err) != 0);
    CHECK(run("--probe mono --label a --load wat", &c, err) != 0);
    CHECK(run("--probe mono --label a --bogus", &c, err) != 0);
    CHECK(run("--probe mono --probe mono --label a", &c, err) != 0);
    CHECK(run("--probe mono --label a --label b", &c, err) != 0);
    CHECK(run("--probe mono --label a --limit 30 --limit 40", &c, err) != 0);
    CHECK(run("--probe mono --load spin --exits --exits --label a", &c, err) != 0);
    CHECK(run("--probe mono-hrt --allow-hrt --allow-hrt --label a", &c, err) != 0);
    CHECK(run("--probe mono --load spin --load spin --label a", &c, err) != 0);
    CHECK(run("--probe mono --load spin --spinner-cpu 0 --spinner-cpu 1 --label a", &c, err) != 0);
    CHECK(run("--probe mono --receiver-cpu 0 --receiver-cpu 1 --label a", &c, err) != 0);
    /* an option that needs a value but is the last argument must be refused, not read past the end of argv */
    CHECK(run("--label a --probe", &c, err) != 0);
    CHECK(run("--probe mono --label", &c, err) != 0);
    CHECK(run("--probe mono --label a --load", &c, err) != 0);
    CHECK(run("--probe mono --label a --receiver-cpu", &c, err) != 0);
    CHECK(run("--probe mono --load spin --label a --spinner-cpu", &c, err) != 0);
    /* empty-string values (argv entries that exist but are empty) are refused */
    {
        char *argv[] = { "timer_probe2", "--probe", "mono", "--label", "a", "--receiver-cpu", "", NULL };
        CHECK(p2_parse(7, argv, &c, err, 160) != 0);
        char *argv2[] = { "timer_probe2", "--probe", "mono", "--label", "a", "--limit", "", NULL };
        CHECK(p2_parse(7, argv2, &c, err, 160) != 0);
    }

    /* semantic rules */
    CHECK(run("--probe cpu-xproc --label a", &c, err) != 0 && strstr(err, "spin") != NULL);          /* idle CPU timer would never fire */
    CHECK(run("--probe cpu-xproc --load idle --label a", &c, err) != 0);
    CHECK(run("--probe mono-hrt --label a", &c, err) != 0 && strstr(err, "allow-hrt") != NULL);       /* HRT needs the approval flag */
    CHECK(run("--probe mono --allow-hrt --label a", &c, err) != 0);                                  /* flag only with the HRT probe */
    CHECK(run("--probe mono --spinner-cpu 0 --label a", &c, err) != 0);                              /* pinning a spinner that does not exist */
    CHECK(run("--probe mono --exits --label a", &c, err) != 0);                                      /* waker only in the busy condition */

    /* run-mask */
    CHECK(p2_runmask(0, 1) == 1u);
    CHECK(p2_runmask(1, 2) == 2u);
    CHECK(p2_runmask(0, 2) == 1u);
    CHECK(p2_runmask(7, 8) == 128u);
    CHECK(p2_runmask(2, 2) == 0);   /* cpu out of range */
    CHECK(p2_runmask(-1, 2) == 0);
    CHECK(p2_runmask(0, 0) == 0);
    CHECK(p2_runmask(0, 9) == 0);   /* ncpu above the supported maximum */

    /* nearest-rank percentile (same convention as the earlier diagnostics: index min(n-1, n*p/100)) */
    {
        int64_t v[10] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 };
        CHECK(p2_pct(v, 10, 50) == 6);
        CHECK(p2_pct(v, 10, 95) == 10);
        CHECK(p2_pct(v, 10, 99) == 10);
        CHECK(p2_pct(v, 10, 0) == 1);
        CHECK(p2_pct(v, 10, 100) == 10);   /* clamped to n-1 */
        CHECK(p2_pct(v, 1, 99) == 1);
        CHECK(p2_pct(v, 0, 50) == 0);
    }
    /* sort */
    {
        int64_t v[6] = { 5, -2, 9, 5, 0, 1 };
        CHECK(p2_sort(v, 6) == 0);
        CHECK(v[0] == -2 && v[1] == 0 && v[2] == 1 && v[3] == 5 && v[4] == 5 && v[5] == 9);
        CHECK(p2_sort(v, -1) == 1);
        CHECK(p2_sort(v, P2_MAX_SAMPLES * 4 + 1) == 1);
        CHECK(p2_sort(v, 0) == 0);
        {   /* the documented maximum is accepted and sorted; one more is refused without touching the array */
            static int64_t big[P2_MAX_SAMPLES * 4 + 1];
            for (int i = 0; i < P2_MAX_SAMPLES * 4; i++) {
                big[i] = (P2_MAX_SAMPLES * 4) - i;
            }
            big[P2_MAX_SAMPLES * 4] = 12345;
            CHECK(p2_sort(big, P2_MAX_SAMPLES * 4) == 0 && big[0] == 1 && big[P2_MAX_SAMPLES * 4 - 1] == P2_MAX_SAMPLES * 4);
            CHECK(big[P2_MAX_SAMPLES * 4] == 12345);
        }
    }
    /* lateness and overshoot arithmetic, including negative (early) values */
    CHECK(p2_lateness(1500, 1000) == 500);
    CHECK(p2_lateness(900, 1000) == -100);
    CHECK(p2_lateness(1000, 1000) == 0);
    CHECK(p2_cpu_overshoot(100, 2600, 2500) == 0);
    CHECK(p2_cpu_overshoot(0, 12500000, 2500000) == 10000000);
    CHECK(p2_cpu_overshoot(0, 2000000, 2500000) == -500000);
    CHECK(p2_cpu_overshoot(1000, 1000, 0) == 0);

    printf("test_p2_core: %d checks, %d failed\n", g_checks, g_fail);
    return g_fail == 0 ? 0 : 1;
}
