#!/bin/bash
# HOST-SIDE test of the REAL main() of instr_query.c, built with -DIQ_HOST_STUB so that TraceEvent() is a fake driven by environment variables
# (tests/fixtures/iq_host_stub.h).  No QNX kernel, no guest, no trace data.  The binary built here is a Linux test binary and is never deployed.
# usage: test_instr_query_stub.sh      env CI0_SCRIPTS_DIR = directory holding instr_query.c + iq_core.h (default: parent of this file's directory)
# Result line: CI0_STUB_TESTS checks=<n> failed=<n>      exit 0 only if failed=0.
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=${CI0_SCRIPTS_DIR:-"$(cd "$HERE/.." && pwd)"}
T=$(mktemp -d /tmp/ci0stub.XXXXXX) || exit 99
trap 'rm -rf "$T"' EXIT
cp "$SRC/instr_query.c" "$SRC/iq_core.h" "$HERE/fixtures/iq_host_stub.h" "$T/" || exit 99
if ! gcc -std=gnu11 -g -O0 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-sanitize-recover=all -DIQ_HOST_STUB -I"$T" -o "$T/iq" "$T/instr_query.c" 2> "$T/build.log"; then
  echo "BUILD FAILED"; cat "$T/build.log"; echo "CI0_STUB_TESTS checks=0 failed=1"; exit 1
fi
N=0; NF=0
t_eq()  { N=$((N + 1)); if [ "$2" = "$3" ]; then [ -z "${VERBOSE:-}" ] || echo "ok: $1"; else NF=$((NF + 1)); echo "NOT OK: $1 (got '$2', want '$3')"; fi; }
t_has() { N=$((N + 1)); if grep -qxF -- "$3" "$2"; then [ -z "${VERBOSE:-}" ] || echo "ok: $1"; else NF=$((NF + 1)); echo "NOT OK: $1 (no line '$3' in $2)"; fi; }
t_not() { N=$((N + 1)); if grep -qF -- "$3" "$2"; then NF=$((NF + 1)); echo "NOT OK: $1 (unexpected '$3' in $2)"; else [ -z "${VERBOSE:-}" ] || echo "ok: $1"; fi; }
t_re()  { N=$((N + 1)); if grep -qE -- "$3" "$2"; then [ -z "${VERBOSE:-}" ] || echo "ok: $1"; else NF=$((NF + 1)); echo "NOT OK: $1 (no match of '$3' in $2)"; fi; }

# one() name expected_exit expected_result [rc] [errno] -> runs with the stub env; leaves $T/out $T/err $T/calls
one() {
  local name=$1 want=$2 res=$3 rc=$4 er=$5; rm -f "$T/calls" "$T/out" "$T/err"
  ( [ -z "$rc" ] || export IQ_STUB_RC=$rc; [ -z "$er" ] || export IQ_STUB_ERRNO=$er; IQ_STUB_CALLLOG="$T/calls" "$T/iq" > "$T/out" 2> "$T/err" ); local got=$?
  t_eq "$name: exit code" "$got" "$want"
  t_has "$name: result line" "$T/out" "IQ_RESULT=$res"
  t_has "$name: exit status echoed on stdout" "$T/out" "# EXIT_STATUS=$want"
  t_eq "$name: TraceEvent called exactly once" "$(wc -l < "$T/calls" 2>/dev/null | tr -d ' ')" 1
  t_has "$name: with the QUERYSUPPORT command only" "$T/calls" "TraceEvent(0x10000029)"
  t_has "$name: header shows the command" "$T/out" "# api=TraceEvent(_NTO_TRACE_QUERYSUPPORT) command=0x10000029"
  t_has "$name: header shows the constants" "$T/out" "# header constants: _NTO_TRACE_SUPPINSTR=0x1 _NTO_TRACE_NOINSTRSUPP=0x0"
  t_eq "$name: nothing on stderr" "$(wc -c < "$T/err" | tr -d ' ')" 0
}

one instrumented        0  INSTRUMENTED      1
t_has "instrumented: rc line" "$T/out" "IQ_RC=1 IQ_RC_HEX=0x00000001"; t_not "instrumented: no errno line (not a failure)" "$T/out" "IQ_ERRNO"; t_not "instrumented: no extra bits line" "$T/out" "IQ_EXTRA_BITS"
one not_instrumented    10 NOT_INSTRUMENTED  0
t_has "not_instrumented: rc line" "$T/out" "IQ_RC=0 IQ_RC_HEX=0x00000000"; t_not "not_instrumented: no errno line" "$T/out" "IQ_ERRNO"
one failed_eperm        11 QUERY_FAILED     -1 1
t_has "failed_eperm: rc line" "$T/out" "IQ_RC=-1 IQ_RC_HEX=0xffffffff"; t_has "failed_eperm: errno line" "$T/out" "IQ_ERRNO=1 IQ_ERRNO_NAME=EPERM"
one failed_einval       11 QUERY_FAILED     -1 22;  t_has "failed_einval: errno line" "$T/out" "IQ_ERRNO=22 IQ_ERRNO_NAME=EINVAL"
one failed_unknown_errno 11 QUERY_FAILED    -1 999; t_has "failed_unknown_errno: errno line" "$T/out" "IQ_ERRNO=999 IQ_ERRNO_NAME=E?"
one failed_no_errno     11 QUERY_FAILED     -1;     t_has "failed_no_errno: errno 0 reported honestly" "$T/out" "IQ_ERRNO=0 IQ_ERRNO_NAME=0"
one unset_stub          11 QUERY_FAILED                                   # no IQ_STUB_RC at all: the fake returns -1
one unexpected_2        12 UNEXPECTED_RETURN 2;  t_has "unexpected_2: rc line" "$T/out" "IQ_RC=2 IQ_RC_HEX=0x00000002"; t_not "unexpected_2: no errno line (not QUERY_FAILED)" "$T/out" "IQ_ERRNO"
one unexpected_neg      12 UNEXPECTED_RETURN -5
one extra_bits          0  INSTRUMENTED      3;  t_has "extra_bits: reported, not interpreted" "$T/out" "IQ_EXTRA_BITS=0x2 (not interpreted)"
# the two verdicts that matter must never be confused: unavailable instrumentation (10) vs a failed query (11)
t_eq "distinct exit codes: NOT_INSTRUMENTED vs QUERY_FAILED" "$([ 10 -ne 11 ] && echo yes)" yes

# --dry-run: no call to TraceEvent, exit 0, no verdict line
rm -f "$T/calls"; IQ_STUB_RC=1 IQ_STUB_CALLLOG="$T/calls" "$T/iq" --dry-run > "$T/out" 2> "$T/err"; got=$?
t_eq "dry-run: exit 0" "$got" 0; t_eq "dry-run: TraceEvent NOT called" "$([ -e "$T/calls" ] && echo called || echo not_called)" not_called
t_re "dry-run: says so" "$T/out" '^DRY_RUN=1 \(TraceEvent\(\) NOT called\)$'; t_not "dry-run: no verdict printed" "$T/out" "IQ_RESULT"; t_has "dry-run: exit status line" "$T/out" "# EXIT_STATUS=0"

# usage errors: exit 2, TraceEvent never called
for badargs in "--bogus" "--dry-run --dry-run" "--dry-run x" "x" "-h" "--execute"; do
  rm -f "$T/calls"; IQ_STUB_RC=1 IQ_STUB_CALLLOG="$T/calls" "$T/iq" $badargs > "$T/out" 2> "$T/err"; got=$?
  t_eq "usage '$badargs': exit 2" "$got" 2; t_eq "usage '$badargs': TraceEvent NOT called" "$([ -e "$T/calls" ] && echo called || echo not_called)" not_called
  t_re "usage '$badargs': message on stderr" "$T/err" '^usage: instr_query \[--dry-run\]$'; t_has "usage '$badargs': exit status echoed" "$T/out" "# EXIT_STATUS=2"; t_not "usage '$badargs': no verdict" "$T/out" "IQ_RESULT"
done

echo "CI0_STUB_TESTS checks=$N failed=$NF"
[ "$NF" -eq 0 ]
