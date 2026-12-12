#!/bin/bash
# PREPARED, NOT EXECUTED.  Host-side driver (Git Bash / bash) for the CI-0 tooling.  It is the ONLY place in CI-0 that can touch a guest, and it
# does so only with  --execute  AND an approval variable:   CI0_APPROVED=CI-1   (deploy --set query | query)
#                                                            CI0_APPROVED=CI-2   (deploy --set trace | trace)
# Those packets are in CI0_APPROVAL_REQUESTS.md; setting the variable is how an approved packet is recorded for ONE invocation.  CI-0 itself did not set it.
#
# usage: ci0_host.sh [--execute] deploy --set query|trace --build-dir DIR
#        ci0_host.sh [--execute] query  --label L --dest DIR
#        ci0_host.sh [--execute] trace  --label L --dest DIR --duration S --probe-limit S --tracelogger PATH [--filter N]... [--buffers K]
#                                       [--max-size SIZE] [--wide] [--ring] [--attr K=V]... -- PROBE [ARGS...]
#   DEFAULT IS A DRY RUN: it prints the exact ssh/scp command lines and the local files it would read, contacts nothing, creates nothing.
#   --dest/<label> must NOT exist (evidence is never overwritten).  One ssh run, one scp, no retry, no reboot, no reset.
#   deploy --set query  copies instr_query + instrumentation_query.sh      deploy --set trace  copies trace_wrapper.sh
#   Guest directory: /tmp/tf-blocker/ci0  (outputs in /tmp/tf-blocker/ci0/out/<label>).  Alias: TF_GUEST (default tf-qnx); ssh config: CI0_SSH_CONFIG
#   (default C:/tf-qnx/keys/ssh_config, the file the existing run_one.sh uses).
# Exit status:  0 ok   (query: the probe's own 0 / 10 / 11 / 12 is passed through: 0 INSTRUMENTED, 10 NOT_INSTRUMENTED, 11 QUERY_FAILED, 12 UNEXPECTED_RETURN)
#               1 anomaly (trace wrapper nonzero, status file missing, cksum mismatch)   9 usage / local refusal (existing dest, missing file)
#               30 refused: --execute without the matching CI0_APPROVED   40 ssh failed or the remote returned an unexpected status   41 scp failed
set -u
SSHC="${CI0_SSH_CONFIG:-C:/tf-qnx/keys/ssh_config}"
GUEST="${TF_GUEST:-tf-qnx}"
GDIR=/tmp/tf-blocker/ci0
here="$(cd "$(dirname "$0")" && pwd)"
SSHO="-F \"$SSHC\" -o ConnectTimeout=15 -o BatchMode=yes"

die() { echo "ci0_host.sh: $1" >&2; exit 9; }
is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 6 ]; }
valid_label() { case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac; [ "${#1}" -le 47 ]; }
valid_abs() { case "$1" in /*) ;; *) return 1 ;; esac; case "$1" in *[!A-Za-z0-9_./-]*|*..*) return 1 ;; esac; return 0; }

mode=dry
if [ "${1:-}" = "--execute" ]; then mode=exec; shift; fi
[ "${1:-}" = "--dry-run" ] && shift
cmd=${1:-}; [ -n "$cmd" ] || die "usage: ci0_host.sh [--execute] deploy|query|trace ..."; shift
case "$cmd" in deploy|query|trace) ;; *) die "unknown subcommand: $cmd" ;; esac

set_=; bdir=; label=; dest=; dur=; plim=; tl=; buffers=; maxsize=; wide=; ring=; filters=; attrs=
while [ $# -gt 0 ]; do
  case "$1" in
    --set)          [ $# -ge 2 ] || die "--set needs a value"; set_=$2; shift 2 ;;
    --build-dir)    [ $# -ge 2 ] || die "--build-dir needs a value"; bdir=$2; shift 2 ;;
    --label)        [ $# -ge 2 ] || die "--label needs a value"; label=$2; shift 2 ;;
    --dest)         [ $# -ge 2 ] || die "--dest needs a value"; dest=$2; shift 2 ;;
    --duration)     [ $# -ge 2 ] || die "--duration needs a value"; dur=$2; shift 2 ;;
    --probe-limit)  [ $# -ge 2 ] || die "--probe-limit needs a value"; plim=$2; shift 2 ;;
    --tracelogger)  [ $# -ge 2 ] || die "--tracelogger needs a value"; tl=$2; shift 2 ;;
    --buffers)      [ $# -ge 2 ] || die "--buffers needs a value"; buffers=$2; shift 2 ;;
    --max-size)     [ $# -ge 2 ] || die "--max-size needs a value"; maxsize=$2; shift 2 ;;
    --wide)         wide=1; shift ;;
    --ring)         ring=1; shift ;;
    --filter)       [ $# -ge 2 ] || die "--filter needs a value"; case "$2" in 0|1|2|3|4|6|7) ;; *) die "bad --filter: $2" ;; esac; filters="$filters --filter $2"; shift 2 ;;
    --attr)         [ $# -ge 2 ] || die "--attr needs a value"; case "$2" in *[!A-Za-z0-9_.=-]*|*TRACE_*|*::*) die "bad --attr: $2" ;; esac;
                    case "$2" in =*|*=|*=*=*) die "bad --attr (need KEY=VALUE with exactly one =): $2" ;; esac
                    case "$2" in *=*) ;; *) die "bad --attr (need KEY=VALUE): $2" ;; esac
                    attrs="$attrs --attr $2"; shift 2 ;;
    --)             shift; break ;;
    *)              die "unknown argument: $1" ;;
  esac
done

approval=
case "$cmd:$set_" in
  deploy:query) approval=CI-1 ;;
  deploy:trace) approval=CI-2 ;;
  deploy:*)     die "deploy needs --set query|trace" ;;
  query:*)      approval=CI-1 ;;
  trace:*)      approval=CI-2 ;;
esac
if [ "$cmd" != deploy ]; then [ -z "$set_" ] || die "--set is only for deploy"; fi

refuse_unapproved() {
  if [ "${CI0_APPROVED:-}" != "$approval" ]; then
    echo "REFUSED: --execute needs the explicit user approval of packet $approval (set CI0_APPROVED=$approval for this one invocation); nothing was contacted" >&2
    exit 30
  fi
}

# ------------------------------------------------------------ deploy
if [ "$cmd" = deploy ]; then
  [ -n "$bdir" ] || die "--build-dir is required"
  if [ "$set_" = query ]; then files=("$bdir/instr_query" "$here/instrumentation_query.sh"); else files=("$here/trace_wrapper.sh"); fi
  for f in "${files[@]}"; do [ -f "$f" ] || die "missing file: $f"; done
  echo "files to copy (host cksum):"; for f in "${files[@]}"; do echo "  $(cksum < "$f") $(basename "$f")"; done
  names=; for f in "${files[@]}"; do names="$names $GDIR/$(basename "$f")"; done
  if [ "$mode" = dry ]; then
    echo "DRY RUN (nothing executed, nothing contacted). Would run (approval packet $approval required):"
    echo "  ssh $SSHO $GUEST 'mkdir -p $GDIR/out'"
    echo "  scp $SSHO <the files above> $GUEST:$GDIR/"
    echo "  ssh $SSHO $GUEST 'chmod 755$names; cksum$names'"
    echo "NOTE: a dry run does not prove that the guest is reachable or compatible."
    exit 0
  fi
  refuse_unapproved
  ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "mkdir -p $GDIR/out" || exit 40
  scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "${files[@]}" "$GUEST:$GDIR/" || exit 41
  out=$(ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "chmod 755$names; cksum$names") || { echo "$out"; exit 40; }
  echo "$out"
  ok=1
  for f in "${files[@]}"; do
    h=$(cksum < "$f" | awk '{print $1" "$2}')
    printf '%s\n' "$out" | grep -q "^$h $GDIR/$(basename "$f")$" || { echo "CKSUM MISMATCH: $(basename "$f")"; ok=0; }
  done
  if [ $ok -eq 1 ]; then echo "DEPLOY OK"; exit 0; fi
  echo "DEPLOY FAILED"; exit 1
fi

# ------------------------------------------------------------ query / trace
valid_label "$label" || die "bad or missing --label (A-Za-z0-9_-, 1..47)"
[ -n "$dest" ] || die "--dest is required"
valid_abs "$GDIR/out/$label" || die "internal: bad guest path"
GOUT="$GDIR/out/$label"
if [ "$cmd" = query ]; then
  [ $# -eq 0 ] || die "query takes no probe arguments"
  remote="sh $GDIR/instrumentation_query.sh --execute --label $label --outdir $GOUT --binary $GDIR/instr_query"
  tmo=60
else
  is_uint "$dur" && [ "$dur" -ge 5 ] && [ "$dur" -le 120 ] || die "bad --duration (5..120)"
  is_uint "$plim" && [ "$plim" -ge 20 ] && [ "$plim" -le 600 ] || die "bad --probe-limit (20..600)"
  valid_abs "$tl" || die "bad --tracelogger path"
  [ $# -ge 1 ] || die "a probe command is required after --"
  valid_abs "$1" || die "bad probe path"
  for a in "$@"; do case "$a" in ''|*[!A-Za-z0-9_./=,-]*) die "bad probe argument: $a" ;; esac; done
  extra=
  [ -z "$buffers" ] || { is_uint "$buffers" || die "bad --buffers"; extra="$extra --buffers $buffers"; }
  [ -z "$maxsize" ] || { case "$maxsize" in ''|*[!0-9KM]*) die "bad --max-size" ;; esac; extra="$extra --max-size $maxsize"; }
  [ -z "$wide" ] || extra="$extra --wide"
  [ -z "$ring" ] || extra="$extra --ring"
  remote="sh $GDIR/trace_wrapper.sh --execute --label $label --outdir $GOUT --duration $dur --probe-limit $plim --tracelogger $tl$filters$extra$attrs -- $*"
  tmo=$((plim + dur + 90))
fi

if [ "$mode" = dry ]; then
  echo "DRY RUN (nothing executed, nothing contacted, nothing created). Would run (approval packet $approval required):"
  echo "mkdir \"$dest/$label\"   # refused if it already exists"
  echo "timeout $tmo ssh $SSHO $GUEST \"$remote\""
  echo "scp -r $SSHO \"$GUEST:$GOUT/*\" \"$dest/$label/\""
  echo "sha256sum of the collected files -> $dest/$label/SHA256SUMS ; host_driver.txt records start/end and the return codes"
  echo "NOTE: a dry run does not prove that the guest is reachable or that the tools work on it."
  exit 0
fi

refuse_unapproved
[ ! -e "$dest/$label" ] || die "REFUSED: $dest/$label already exists (evidence is never overwritten); choose a new label"
mkdir -p "$dest/$label" || die "cannot create $dest/$label"
start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
timeout "$tmo" ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" "$remote" > "$dest/$label/ssh_stdout.txt" 2> "$dest/$label/ssh_stderr.txt"
sshrc=$?
end=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo "host_start_utc=$start host_end_utc=$end ssh_rc=$sshrc packet=$approval command=$cmd label=$label" > "$dest/$label/host_driver.txt"
( cd "$dest/$label" && timeout 90 scp -r -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST:$GOUT/*" . > scp_stdout.txt 2>&1 )
scprc=$?
echo "scp_rc=$scprc" >> "$dest/$label/host_driver.txt"
( cd "$dest/$label" && sha256sum -- * 2>/dev/null | grep -v ' SHA256SUMS$' > SHA256SUMS )
verdict=OK; rc=0
if [ "$cmd" = query ]; then
  case "$sshrc" in 0|10|11|12) rc=$sshrc ;; *) rc=40; verdict="ANOMALY(ssh_rc=$sshrc)" ;; esac
else
  if [ "$sshrc" -ne 0 ]; then rc=1; verdict="ANOMALY(wrapper_exit=$sshrc)"; fi
  [ -f "$dest/$label/$label.status" ] || { rc=1; verdict="ANOMALY(no status file)"; }
fi
if [ "$scprc" -ne 0 ]; then rc=41; verdict="ANOMALY(scp_rc=$scprc)"; fi
echo "verdict=$verdict host_exit=$rc" >> "$dest/$label/host_driver.txt"
cat "$dest/$label/host_driver.txt"
exit "$rc"
