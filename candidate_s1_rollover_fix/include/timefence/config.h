/* Control-command parser for the text protocol written to /dev/timefence/ctl and used
 * for config files. Pure C, no QNX calls.
 *
 *   create <name> budget=<pct> window=<n><ns|us|ms|s> [mode=adaptive|hard]
 *   modify <name> [budget=<pct>] [window=<dur>] [mode=adaptive|hard]   (at least one)
 *   remove <name>
 *   join   <name> pid=<pid>
 *
 * <pct> is a percentage of total machine CPU with at most two decimals ("20", "12.5", "7.25%").
 * mode=hard (SIGSTOP/SIGCONT) is an explicit opt-in; adaptive is the default.
 */
#ifndef TIMEFENCE_CONFIG_H
#define TIMEFENCE_CONFIG_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "timefence/acct.h"
#include "timefence/types.h"

#define TF_CMD_MAX_LEN 256

/* Zero is deliberately invalid: a zeroed or failed-parse tf_cmd_t can never act as a command. */
typedef enum { TF_CMD_NONE = 0, TF_CMD_CREATE, TF_CMD_MODIFY, TF_CMD_REMOVE, TF_CMD_JOIN } tf_cmd_kind_t;
typedef enum { TF_MODE_ADAPTIVE, TF_MODE_HARD } tf_mode_t;

typedef struct {
    tf_cmd_kind_t kind;
    char name[TF_NAME_MAX];
    bool has_budget, has_window, has_mode, has_pid;
    uint32_t budget_bp;
    tf_ns_t window_ns;
    tf_mode_t mode;
    int32_t pid;
} tf_cmd_t;

/* Parse one command line (no trailing-newline requirement). On failure returns TF_EINVAL
 * or TF_ERANGE and writes a human-readable reason into err (always NUL-terminated if errlen > 0).
 * Range checks here are syntactic (e.g. pct <= 100); budget/window policy is checked by acct.
 *
 * Guarantees (both entry points):
 *   - `out` is either a complete valid command or entirely zero (kind == TF_CMD_NONE);
 *   - only printable ASCII plus space/TAB/CR/LF are accepted; every other byte, including NUL,
 *     is rejected, and error text therefore never contains control or non-ASCII bytes;
 *   - exactly one command per call: a second command on a following line is an error;
 *   - no allocation, no global or static mutable state (reentrant), no system or shell calls. */
tf_status_t tf_cmd_parse(const char *line, tf_cmd_t *out, char *err, size_t errlen);

/* Length-delimited entry point for buffers that come from write(): `buf` need not be
 * NUL-terminated; exactly `len` bytes are read (1 <= len < TF_CMD_MAX_LEN). An embedded NUL is an
 * error, so a command can never be silently truncated. Use this, not tf_cmd_parse(), for any
 * data that is not already known to be a C string. */
tf_status_t tf_cmd_parse_buf(const char *buf, size_t len, tf_cmd_t *out, char *err, size_t errlen);

/* "20" / "12.5" / "7.25%" -> basis points (2000 / 1250 / 725). Rejects >2 decimals, >100, junk. */
tf_status_t tf_parse_pct_bp(const char *s, uint32_t *bp_out);
/* "<n>ns|us|ms|s" -> ns. Unit is mandatory. Rejects overflow and zero. */
tf_status_t tf_parse_duration_ns(const char *s, tf_ns_t *ns_out);

#endif /* TIMEFENCE_CONFIG_H */
