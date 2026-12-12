#!/bin/bash
# PREPARED, NOT EXECUTED.  Copies the two prepared programs and the guest wrapper into /tmp/tf-blocker on a guest (Git Bash).
# usage: deploy_to_guest.sh [--dry-run] <build_dir containing c4_matrix and timer_probe2>
# It writes ONLY under /tmp/tf-blocker on the guest, runs nothing from there, and verifies each copied file by cksum.
# Needs a separate approval (it is the first action that touches a guest). The target alias comes from TF_GUEST (default tf-qnx).
set -u
dry=0
if [ "${1:-}" = "--dry-run" ]; then dry=1; shift; fi
bd=${1:?usage: deploy_to_guest.sh [--dry-run] <build_dir>}
here="$(cd "$(dirname "$0")" && pwd)"
SSHC="C:/tf-qnx/keys/ssh_config"
GUEST="${TF_GUEST:-tf-qnx}"
files=("$bd/c4_matrix" "$bd/timer_probe2" "$here/probe_remote.sh")
for f in "${files[@]}"; do [ -f "$f" ] || { echo "missing file: $f"; exit 9; }; done
echo "files to copy (host cksum):"; for f in "${files[@]}"; do echo "  $(cksum < "$f") $(basename "$f")"; done
if [ $dry -eq 1 ]; then
  echo "DRY RUN (nothing executed). Would run:"
  echo "  ssh -F \"$SSHC\" -o BatchMode=yes $GUEST 'mkdir -p /tmp/tf-blocker/out'"
  echo "  scp -F \"$SSHC\" -o BatchMode=yes <the three files> $GUEST:/tmp/tf-blocker/"
  echo "  ssh ... 'chmod 755 /tmp/tf-blocker/c4_matrix /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; cksum /tmp/tf-blocker/*'"
  exit 0
fi
ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" 'mkdir -p /tmp/tf-blocker/out' || exit 1
scp -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "${files[@]}" "$GUEST:/tmp/tf-blocker/" || exit 1
ssh -F "$SSHC" -o ConnectTimeout=15 -o BatchMode=yes "$GUEST" 'chmod 755 /tmp/tf-blocker/c4_matrix /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh; cksum /tmp/tf-blocker/c4_matrix /tmp/tf-blocker/timer_probe2 /tmp/tf-blocker/probe_remote.sh' > /tmp/tf_deploy_cksum.$$ 2>&1 || { cat /tmp/tf_deploy_cksum.$$; exit 1; }
cat /tmp/tf_deploy_cksum.$$
ok=1
for f in "${files[@]}"; do
  h=$(cksum < "$f" | awk '{print $1" "$2}')
  grep -q "^$h /tmp/tf-blocker/$(basename "$f")$" /tmp/tf_deploy_cksum.$$ || { echo "CKSUM MISMATCH: $(basename "$f")"; ok=0; }
done
rm -f /tmp/tf_deploy_cksum.$$
[ $ok -eq 1 ] && echo "DEPLOY OK" || { echo "DEPLOY FAILED"; exit 1; }
