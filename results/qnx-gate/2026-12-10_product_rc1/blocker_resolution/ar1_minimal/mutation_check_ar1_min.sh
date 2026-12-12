#!/bin/bash
# HOST-ONLY mutation check of deploy_ar1_min.sh: each mutant is a temp copy of the script run against test_deploy_ar1_min.sh
# (fake ssh/scp, fixture files). Expected: every mutant killed. The real script is never modified. Run under bash (WSL).
D="/mnt/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence/results/qnx-gate/2026-12-10_product_rc1/blocker_resolution/ar1_minimal"
cd "$D" || exit 9
M=$(mktemp -d /tmp/ar1mut.XXXXXX); n=0; killed=0; surv=0
mut() { # name perl-expression
  n=$((n+1)); cp deploy_ar1_min.sh "$M/m.sh"; perl -0pi -e "$2" "$M/m.sh"
  if cmp -s deploy_ar1_min.sh "$M/m.sh"; then echo "$1 NOT-APPLIED"; return; fi
  AR1_SUT="$M/m.sh" bash test_deploy_ar1_min.sh >/dev/null 2>&1 && { echo "$1 SURVIVED"; surv=$((surv+1)); } || { echo "$1 killed"; killed=$((killed+1)); }
}
mut M01_copy_c4        's/BatchMode=yes timer_probe2 "/BatchMode=yes timer_probe2 c4_matrix "/'
mut M02_no_approval    's/\[ "\$\{AR1_APPROVED:-\}" = "AR-1" \] \|\|/true ||/'
mut M03_no_exists      's/if \[ -e \$GDIR\/timer_probe2 \] \|\| \[ -e \$GDIR\/probe_remote.sh \]; then echo AR1_TARGET_EXISTS; exit 3; fi; //'
mut M04_skip_ck2       's/\|\| \{ echo "CKSUM MISMATCH: probe_remote.sh"; ok=0; \}/|| true/'
mut M05_skip_ck1       's/\|\| \{ echo "CKSUM MISMATCH: timer_probe2";    ok=0; \}/|| true/'
mut M06_dry_runs       's/if \[ "\$mode" = dry \]; then/if false; then/'
mut M07_no_hash_tp2    's/\[ "\$h1" = "\$SHA_TP2" \] \|\|/true ||/'
mut M08_no_hash_pr     's/\[ "\$h2" = "\$SHA_PR" \]  \|\|/true ||/'
mut M09_overwrite_ev   's/\[ ! -e "\$ev" \] \|\| \{[^}]*\}/true/'
mut M10_chmod_777      's/chmod 755/chmod 777/'
mut M11_retry          's/(o=\$\(timeout 120 scp[^\n]*\n[^\n]*\n  \[ \$rc -eq 0 \] \|\| \{ fail "step 2a)/$1/; s/fail "step 2a \(scp timer_probe2\)"; return 1;/echo ignored;/'
mut M12_out_dir        's/mkdir -p \$GDIR &&/mkdir -p \$GDIR\/out \&\&/'
mut M13_abs_scp        's/o=\$\(cd "\$build" && timeout 120 scp -F "\$SSHC" -o ConnectTimeout=15 -o BatchMode=yes timer_probe2/o=\$(timeout 120 scp -F "\$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "\$build\/timer_probe2"/'
mut M14_marker_ignored 's/\{ \[ \$rc -eq 0 \] && printf .%s\\n. "\$o" \| tr -d .\\r. \| grep -q .\^AR1_MKDIR_OK\$.; \}/true/'
mut M15_rc_ignored     's/exit \$rc\n\z/exit 0\n/'
mut M16_scp2_skipped   's/o=\$\(cd "\$PRDIR" && timeout 120 scp[^\n]*\n/o=""; rc=0\n/'
echo "mutants=$n killed=$killed survived=$surv"
rm -rf "$M"
