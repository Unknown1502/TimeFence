#!/bin/sh
# PREPARED, NOT EXECUTED ON ANY TARGET.  Guest-side wrapper for the CI-0 instrumentation query probe (instr_query).
# POSIX sh only (no arrays, no [[ ]], no local): the QNX /bin/sh is ksh-compatible.  Written to run under dash, bash --posix, and the QNX ksh.
#
# usage: instrumentation_query.sh [--dry-run | --execute] --label L --outdir DIR --binary PATH
#   DEFAULT IS --dry-run: it prints what would happen and executes NOTHING, creates NOTHING, checks nothing on disk.
#   --execute runs the probe once.  It never retries, never starts tracing, never changes the system.
#   --label   [A-Za-z0-9_-], 1..47 chars          --outdir  absolute path, safe characters, must NOT exist (evidence is never overwritten)
#   --binary  absolute path of the instr_query program (built by build_ci0.ps1)
#
# Exit status:  0 / 10 / 11 / 12   the probe's own status, passed through unchanged:
#                                   0 INSTRUMENTED, 10 NOT_INSTRUMENTED, 11 QUERY_FAILED, 12 UNEXPECTED_RETURN
#               20  usage / invalid argument        21  binary missing or not executable (execute mode)
#               22  output directory problem        23  probe ended abnormally (signal, unknown status, or its status and its
#                                                       IQ_RESULT line disagree)
# Files created in --outdir (execute mode only):  <label>.meta.txt  <label>.stdout.txt  <label>.stderr.txt  <label>.status
# Cleanup: nothing outside --outdir is ever written; the directory is evidence and is left in place.

MODE=dry; MODE_SEEN=; LABEL=; OUTDIR=; BIN=; SEEN_LABEL=; SEEN_OUT=; SEEN_BIN=

usage() {
  echo "usage: instrumentation_query.sh [--dry-run | --execute] --label L --outdir DIR --binary PATH" >&2
}
die_usage() { echo "instrumentation_query.sh: $1" >&2; usage; exit 20; }

valid_label() {
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  [ "${#1}" -le 47 ]
}
valid_abs_path() {
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *[!A-Za-z0-9_./-]*) return 1 ;; esac
  case "$1" in *..*) return 1 ;; esac
  return 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run|--execute)
      [ -z "$MODE_SEEN" ] || die_usage "--dry-run/--execute given more than once"
      MODE_SEEN=1; if [ "$1" = "--execute" ]; then MODE=exec; else MODE=dry; fi; shift ;;
    --label)  [ -z "$SEEN_LABEL" ] || die_usage "--label given twice"; [ $# -ge 2 ] || die_usage "--label needs a value"; SEEN_LABEL=1; LABEL=$2; shift 2 ;;
    --outdir) [ -z "$SEEN_OUT" ]   || die_usage "--outdir given twice"; [ $# -ge 2 ] || die_usage "--outdir needs a value"; SEEN_OUT=1; OUTDIR=$2; shift 2 ;;
    --binary) [ -z "$SEEN_BIN" ]   || die_usage "--binary given twice"; [ $# -ge 2 ] || die_usage "--binary needs a value"; SEEN_BIN=1; BIN=$2; shift 2 ;;
    *) die_usage "unknown argument: $1" ;;
  esac
done
[ -n "$LABEL" ]  || die_usage "--label is required"
[ -n "$OUTDIR" ] || die_usage "--outdir is required"
[ -n "$BIN" ]    || die_usage "--binary is required"
valid_label "$LABEL"      || die_usage "bad --label (allowed: A-Z a-z 0-9 _ -, 1..47 characters)"
valid_abs_path "$OUTDIR"  || die_usage "bad --outdir (absolute path, characters A-Za-z0-9_./- only, no '..')"
valid_abs_path "$BIN"     || die_usage "bad --binary (absolute path, characters A-Za-z0-9_./- only, no '..')"

P="$OUTDIR/$LABEL"

if [ "$MODE" = dry ]; then
  echo "DRY RUN (nothing executed, nothing created, nothing checked on disk)"
  echo "tool:        instrumentation_query.sh (guest side)"
  echo "would run:   $BIN"
  echo "arguments:   (none)"
  echo "privileges:  none documented as required (TraceEvent() 'query' commands do not need PROCMGR_AID_TRACE); not verified on any guest"
  echo "api called:  TraceEvent(_NTO_TRACE_QUERYSUPPORT) once; no tracing started, no buffer allocated, no kernel setting touched"
  echo "bounds:      the probe sets alarm(10); it is not retried"
  echo "files that would be created (all under $OUTDIR):"
  echo "  $P.meta.txt  $P.stdout.txt  $P.stderr.txt  $P.status"
  echo "checks done only with --execute: binary exists and is executable; $OUTDIR does not exist (it is created, never overwritten)"
  echo "cleanup:     none needed; nothing outside $OUTDIR is written; the directory is evidence and stays"
  echo "result map:  exit 0 INSTRUMENTED | 10 NOT_INSTRUMENTED | 11 QUERY_FAILED | 12 UNEXPECTED_RETURN | 21 binary missing | 22 outdir problem | 23 abnormal"
  echo "NOTE: a dry run shows the command only; it does not prove the binary or the call work on any target."
  exit 0
fi

# ---- execute mode ----
if [ ! -f "$BIN" ] || [ ! -x "$BIN" ]; then
  echo "REFUSED: binary missing or not executable: $BIN" >&2
  exit 21
fi
PARENT=${OUTDIR%/*}; [ -n "$PARENT" ] || PARENT=/
if [ ! -d "$PARENT" ]; then echo "REFUSED: parent directory does not exist: $PARENT" >&2; exit 22; fi
if [ -e "$OUTDIR" ]; then echo "REFUSED: $OUTDIR already exists (evidence is never overwritten)" >&2; exit 22; fi
mkdir "$OUTDIR" || { echo "REFUSED: cannot create $OUTDIR" >&2; exit 22; }

START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
{
  echo "tool=instrumentation_query.sh"
  echo "label=$LABEL"
  echo "binary=$BIN"
  echo "binary_cksum=$(cksum < "$BIN" 2>&1)"
  echo "start_utc=$START"
  echo "uname=$(uname -a 2>&1)"
  echo "id=$(id 2>&1)"
} > "$P.meta.txt"

"$BIN" > "$P.stdout.txt" 2> "$P.stderr.txt"
RC=$?
END=$(date -u +%Y-%m-%dT%H:%M:%SZ)

RESULT=$(sed -n 's/^IQ_RESULT=//p' "$P.stdout.txt" | head -1)
EXPECT=
case "$RC" in
  0)  EXPECT=INSTRUMENTED ;;
  10) EXPECT=NOT_INSTRUMENTED ;;
  11) EXPECT=QUERY_FAILED ;;
  12) EXPECT=UNEXPECTED_RETURN ;;
esac
CONSISTENT=no
FINAL=23
if [ -n "$EXPECT" ] && [ "$RESULT" = "$EXPECT" ]; then CONSISTENT=yes; FINAL=$RC; fi
{
  echo "exit_code=$RC"
  echo "result=$RESULT"
  echo "consistent=$CONSISTENT"
  echo "wrapper_exit=$FINAL"
  echo "end_utc=$END"
} > "$P.status"

# preserve the probe's own output for whoever called us
cat "$P.stdout.txt"
if [ -s "$P.stderr.txt" ]; then cat "$P.stderr.txt" >&2; fi
echo "# wrapper: probe_exit=$RC result=$RESULT consistent=$CONSISTENT wrapper_exit=$FINAL files=$P.*"
exit "$FINAL"
