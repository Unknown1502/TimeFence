#!/bin/bash
# Mutation check for the host unit tests: every mutant below must make `make test` FAIL.
# Runs on a temporary copy; never modifies the repo. Usage: tests/host/mutation_check.sh
# Exit 0 only if all mutants are killed.
src="$(cd "$(dirname "$0")/../.." && pwd)"
work=$(mktemp -d)
survived=0
run_mutant() {  # $1 label, $2 file, $3 sed expression
  rm -rf "$work/t"; mkdir -p "$work/t"
  cp -r "$src/include" "$src/src" "$src/tests" "$src/Makefile" "$work/t/"
  sed -i "$3" "$work/t/$2"
  if cmp -s "$src/$2" "$work/t/$2"; then echo "MUTANT NOT APPLIED: $1"; survived=1; return; fi
  # A mutant that does not even compile proves nothing: report it as invalid, not as killed.
  if ! make -C "$work/t" build-tests SAN= >/dev/null 2>&1; then echo "INVALID   $1 (does not compile)"; survived=1; return; fi
  if make -C "$work/t" test SAN= >/dev/null 2>&1; then echo "SURVIVED  $1"; survived=1; else echo "KILLED    $1"; fi
}
run_mutant "exit no longer flags incomplete" src/core/acct.c 's|    p->incomplete = true; /\* CPU time since|    /* removed */ (void)0; /* CPU time since|'
run_mutant "arm share not floored at tick"  src/core/budget.c 's|\*out = share < tick_ns ? tick_ns : share;|*out = share;|'
run_mutant "pending does not reserve"       src/core/acct.c 's|return p->pending_bp > p->budget_bp ? p->pending_bp : p->budget_bp;|return p->budget_bp;|'
run_mutant "duplicate key accepted"         src/core/config.c 's|if (\*seen \& k) {|if (0) {|'
run_mutant "anomaly drops consumption"      src/core/acct.c '0,/p->retired_ns = sat_add(p->retired_ns, used(m));/s//(void)0;/'
run_mutant "remaining wraps"                src/core/acct.c 's|return p->budget_ns > c ? p->budget_ns - c : 0;|return p->budget_ns - c;|'
run_mutant "budget off by ncpu"             src/core/budget.c 's|\*out = window_ns \* ncpu \* budget_bp / TF_BP_FULL;|*out = window_ns * budget_bp / TF_BP_FULL;|'
run_mutant "roll forgets rebase"            src/core/acct.c 's|p->members\[i\].base_ns = p->members\[i\].last_ns;|(void)0;|'
run_mutant "pct allows 3 decimals"          src/core/config.c 's|if (p - f >= 2) {|if (p - f >= 3) {|'
run_mutant "NUL byte no longer rejected"      src/core/config.c 's|        if (c == 0) {|        if (c == 255) {|'
run_mutant "control bytes no longer rejected" src/core/config.c 's|        if (!byte_legal(c)) {|        if (!byte_legal(c) \&\& c < 0x80 \&\& c > 0x7e) {|'
run_mutant "leading '-' name allowed"         src/core/acct.c   "s|    if (name\[0\] == '-') {|    if (0) {|"
run_mutant "remove ignores members"           src/core/acct.c   's|    if (p->nmembers > 0) {|    if (0) {|'
run_mutant "failed parse leaves partial out"  src/core/config.c '/tf_status_t st = parse_validated(buf, len, out/{n;s/if (st != TF_OK)/if (0)/}'
run_mutant "duplicate pid allowed in join"    src/core/acct.c   's|    if (find_member(a, pid, \&owner, \&idx) != NULL) {|    if (find_member(a, pid, \&owner, \&idx) != NULL \&\& 0) {|'
run_mutant "name length bound off by one"     src/core/acct.c   's|        if (n >= TF_NAME_MAX - 1) {|        if (n >= TF_NAME_MAX) {|'
run_mutant "modify ignores other partitions"  src/core/acct.c   's|    uint32_t others = tf_acct_committed_bp(a) - reserved_bp(p);|    uint32_t others = 0;|'
run_mutant "oversize command accepted"        src/core/config.c 's|    if (len >= TF_CMD_MAX_LEN) {|    if (len >= TF_CMD_MAX_LEN * 2) {|'
rm -rf "$work"
exit "$survived"
