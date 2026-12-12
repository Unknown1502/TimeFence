/* Control-command parser. Strict: anything not explicitly valid is rejected with a reason.
 * No locale-dependent <ctype.h> calls, no strtok, no dynamic allocation. */
#include <stdio.h>
#include <string.h>

#include "timefence/budget.h"
#include "timefence/config.h"

#define MAX_TOKENS 8

static bool is_digit(char c)
{
    return c >= '0' && c <= '9';
}

static bool is_space(char c)
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static tf_status_t fail(tf_status_t st, char *err, size_t errlen, const char *what, const char *detail)
{
    if (err != NULL && errlen > 0) {
        if (detail != NULL) {
            snprintf(err, errlen, "%s '%s'", what, detail);
        } else {
            snprintf(err, errlen, "%s", what);
        }
    }
    return st;
}

tf_status_t tf_parse_pct_bp(const char *s, uint32_t *bp_out)
{
    if (s == NULL || bp_out == NULL) {
        return TF_EINVAL;
    }
    uint64_t whole = 0;
    bool too_big = false;
    const char *p = s;
    for (; is_digit(*p); p++) {
        if (whole > 1000) {
            too_big = true; /* keep scanning for syntax; the value is already > 100 */
        } else {
            whole = whole * 10 + (uint64_t)(*p - '0');
        }
    }
    if (p == s) {
        return TF_EINVAL;
    }
    uint32_t frac = 0;
    if (*p == '.') {
        const char *f = ++p;
        for (; is_digit(*p); p++) {
            if (p - f >= 2) {
                return TF_EINVAL; /* at most two decimals: basis-point resolution */
            }
            frac = frac * 10 + (uint32_t)(*p - '0');
        }
        if (p == f) {
            return TF_EINVAL;
        }
        if (p - f == 1) {
            frac *= 10;
        }
    }
    if (*p == '%') {
        p++;
    }
    if (*p != '\0') {
        return TF_EINVAL;
    }
    if (too_big || whole > 100) {
        return TF_ERANGE;
    }
    uint32_t bp = (uint32_t)whole * 100u + frac;
    if (bp == 0 || bp > TF_BP_FULL) {
        return TF_ERANGE;
    }
    *bp_out = bp;
    return TF_OK;
}

tf_status_t tf_parse_duration_ns(const char *s, tf_ns_t *ns_out)
{
    if (s == NULL || ns_out == NULL) {
        return TF_EINVAL;
    }
    uint64_t v = 0;
    bool overflow = false;
    const char *p = s;
    for (; is_digit(*p); p++) {
        uint64_t d = (uint64_t)(*p - '0');
        if (v > (UINT64_MAX - d) / 10) {
            overflow = true;
        } else {
            v = v * 10 + d;
        }
    }
    if (p == s) {
        return TF_EINVAL;
    }
    uint64_t mult;
    if (strcmp(p, "ns") == 0) {
        mult = 1;
    } else if (strcmp(p, "us") == 0) {
        mult = TF_NS_PER_US;
    } else if (strcmp(p, "ms") == 0) {
        mult = TF_NS_PER_MS;
    } else if (strcmp(p, "s") == 0) {
        mult = TF_NS_PER_S;
    } else {
        return TF_EINVAL;
    }
    if (overflow || v > UINT64_MAX / mult || v == 0) {
        return TF_ERANGE;
    }
    *ns_out = v * mult;
    return TF_OK;
}

static tf_status_t parse_pid(const char *s, int32_t *out)
{
    uint64_t v = 0;
    const char *p = s;
    for (; is_digit(*p); p++) {
        if (v <= INT32_MAX) {
            v = v * 10 + (uint64_t)(*p - '0');
        }
    }
    if (p == s || *p != '\0') {
        return TF_EINVAL;
    }
    if (v == 0 || v > INT32_MAX) {
        return TF_ERANGE;
    }
    *out = (int32_t)v;
    return TF_OK;
}

/* Which keys each command accepts. */
enum { K_BUDGET = 1, K_WINDOW = 2, K_MODE = 4, K_PID = 8 };

static unsigned allowed_keys(tf_cmd_kind_t kind)
{
    switch (kind) {
    case TF_CMD_CREATE:
    case TF_CMD_MODIFY:
        return K_BUDGET | K_WINDOW | K_MODE;
    case TF_CMD_JOIN:
        return K_PID;
    case TF_CMD_REMOVE:
    case TF_CMD_NONE:
        return 0;
    }
    return 0; /* defensive: out-of-range enum value; no valid kind reaches it */
}

static tf_status_t apply_kv(tf_cmd_t *c, char *tok, unsigned *seen, char *err, size_t errlen)
{
    char *eq = strchr(tok, '=');
    if (eq == NULL || eq == tok) {
        return fail(TF_EINVAL, err, errlen, "expected key=value, got", tok);
    }
    *eq = '\0';
    const char *key = tok, *val = eq + 1;
    unsigned k;
    if (strcmp(key, "budget") == 0) {
        k = K_BUDGET;
    } else if (strcmp(key, "window") == 0) {
        k = K_WINDOW;
    } else if (strcmp(key, "mode") == 0) {
        k = K_MODE;
    } else if (strcmp(key, "pid") == 0) {
        k = K_PID;
    } else {
        return fail(TF_EINVAL, err, errlen, "unknown key", key);
    }
    if ((allowed_keys(c->kind) & k) == 0) {
        return fail(TF_EINVAL, err, errlen, "key not valid for this command:", key);
    }
    if (*seen & k) {
        return fail(TF_EINVAL, err, errlen, "duplicate key", key);
    }
    *seen |= k;

    tf_status_t st;
    switch (k) {
    case K_BUDGET:
        st = tf_parse_pct_bp(val, &c->budget_bp);
        c->has_budget = st == TF_OK;
        return st == TF_OK ? TF_OK : fail(st, err, errlen, "budget must be a percent 0.01-100 (2 decimals), got", val);
    case K_WINDOW:
        st = tf_parse_duration_ns(val, &c->window_ns);
        c->has_window = st == TF_OK;
        return st == TF_OK ? TF_OK : fail(st, err, errlen, "window must be <n>ns|us|ms|s, got", val);
    case K_MODE:
        if (strcmp(val, "adaptive") == 0) {
            c->mode = TF_MODE_ADAPTIVE;
        } else if (strcmp(val, "hard") == 0) {
            c->mode = TF_MODE_HARD;
        } else {
            return fail(TF_EINVAL, err, errlen, "mode must be adaptive or hard, got", val);
        }
        c->has_mode = true;
        return TF_OK;
    default: /* K_PID */
        st = parse_pid(val, &c->pid);
        c->has_pid = st == TF_OK;
        return st == TF_OK ? TF_OK : fail(st, err, errlen, "pid must be 1..2147483647, got", val);
    }
}

/* Input policy (audit F1/F2): only printable ASCII (0x21-0x7e) and the separators space, TAB, CR, LF
 * are legal. Anything else, including NUL and every byte >= 0x80, is rejected before tokenising, so
 * error text that echoes user input can never carry control sequences into a log or terminal. */
static bool byte_legal(unsigned char c)
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || (c >= 0x21 && c <= 0x7e);
}

static tf_status_t parse_validated(const char *src, size_t len, tf_cmd_t *out, char *err, size_t errlen)
{
    char buf[TF_CMD_MAX_LEN];
    memcpy(buf, src, len);
    buf[len] = '\0';

    char *tok[MAX_TOKENS];
    int ntok = 0;
    for (char *p = buf; *p != '\0';) {
        while (is_space(*p)) {
            *p++ = '\0';
        }
        if (*p == '\0') {
            break;
        }
        if (ntok == MAX_TOKENS) {
            return fail(TF_EINVAL, err, errlen, "too many arguments", NULL);
        }
        tok[ntok++] = p;
        while (*p != '\0' && !is_space(*p)) {
            p++;
        }
    }
    if (ntok == 0) {
        return fail(TF_EINVAL, err, errlen, "empty command", NULL);
    }

    memset(out, 0, sizeof *out);
    out->mode = TF_MODE_ADAPTIVE;
    if (strcmp(tok[0], "create") == 0) {
        out->kind = TF_CMD_CREATE;
    } else if (strcmp(tok[0], "modify") == 0) {
        out->kind = TF_CMD_MODIFY;
    } else if (strcmp(tok[0], "remove") == 0) {
        out->kind = TF_CMD_REMOVE;
    } else if (strcmp(tok[0], "join") == 0) {
        out->kind = TF_CMD_JOIN;
    } else {
        return fail(TF_EINVAL, err, errlen, "unknown command", tok[0]);
    }
    if (ntok < 2) {
        return fail(TF_EINVAL, err, errlen, "missing partition name after", tok[0]);
    }
    if (!tf_name_valid(tok[1])) {
        return fail(TF_EINVAL, err, errlen, "invalid partition name (1-15 of A-Z a-z 0-9 _ -, not starting with -)", tok[1]);
    }
    memcpy(out->name, tok[1], strlen(tok[1]) + 1);

    unsigned seen = 0;
    for (int i = 2; i < ntok; i++) {
        tf_status_t st = apply_kv(out, tok[i], &seen, err, errlen);
        if (st != TF_OK) {
            return st;
        }
    }

    switch (out->kind) {
    case TF_CMD_CREATE:
        if (!out->has_budget || !out->has_window) {
            return fail(TF_EINVAL, err, errlen, "create requires budget= and window=", NULL);
        }
        break;
    case TF_CMD_MODIFY:
        if (seen == 0) {
            return fail(TF_EINVAL, err, errlen, "modify requires budget=, window= or mode=", NULL);
        }
        break;
    case TF_CMD_JOIN:
        if (!out->has_pid) {
            return fail(TF_EINVAL, err, errlen, "join requires pid=", NULL);
        }
        break;
    case TF_CMD_REMOVE:
    case TF_CMD_NONE:
        break;
    }
    return TF_OK;
}

tf_status_t tf_cmd_parse_buf(const char *buf, size_t len, tf_cmd_t *out, char *err, size_t errlen)
{
    if (err != NULL && errlen > 0) {
        err[0] = '\0';
    }
    if (out == NULL) {
        return fail(TF_EINVAL, err, errlen, "null output", NULL);
    }
    /* Whatever happens below, `out` is either a fully valid command or all zero (TF_CMD_NONE). */
    memset(out, 0, sizeof *out);
    if (buf == NULL) {
        return fail(TF_EINVAL, err, errlen, "null input", NULL);
    }
    if (len == 0) {
        return fail(TF_EINVAL, err, errlen, "empty command", NULL);
    }
    if (len >= TF_CMD_MAX_LEN) {
        return fail(TF_EINVAL, err, errlen, "command too long", NULL);
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)buf[i];
        if (c == 0) {
            if (err != NULL && errlen > 0) {
                snprintf(err, errlen, "NUL byte in command at offset %zu", i);
            }
            return TF_EINVAL;
        }
        if (!byte_legal(c)) {
            if (err != NULL && errlen > 0) {
                snprintf(err, errlen, "illegal byte 0x%02x at offset %zu", (unsigned)c, i);
            }
            return TF_EINVAL;
        }
    }
    tf_status_t st = parse_validated(buf, len, out, err, errlen);
    if (st != TF_OK) {
        memset(out, 0, sizeof *out);
    }
    return st;
}

tf_status_t tf_cmd_parse(const char *line, tf_cmd_t *out, char *err, size_t errlen)
{
    size_t len = 0;
    if (line != NULL) {
        while (len < TF_CMD_MAX_LEN && line[len] != '\0') {
            len++; /* bounded: never scans past TF_CMD_MAX_LEN bytes of an unterminated string */
        }
    }
    return tf_cmd_parse_buf(line, len, out, err, errlen);
}
