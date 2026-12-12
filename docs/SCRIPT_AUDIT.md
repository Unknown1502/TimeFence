# Script audit (Phase E)

Scope: `scripts/build_qnx.sh`, `scripts/run_qemu.sh`, `scripts/deploy_qemu.sh`, `tools/environment_check.py`.
Method: read every line, `bash -n`, CRLF scan, stub-based tests of the shell logic, and the `mkqnximage` reference
page (QNX SDP 8.0, updated 2026-11-05). `shellcheck` is not installed; nothing was installed.

**No script has run against a real QNX SDK, image or guest.** The stub tests prove argument handling and refusal paths only.
QEMU is **not** claimed to work: no guest has booted.

Tags: **[V]** verified by execution (stub or host), **[D]** from QNX documentation, **[A]** assumption, **[N]** not tested.

## Findings and fixes

| # | File | Finding | Severity [J] | Fix | Test |
|---|---|---|---|---|---|
| S1 | deploy_qemu.sh | `TF_TARGET` went to `ssh`/`scp` unvalidated. `TF_TARGET='-oProxyCommand=...'` is read as an option and **runs a command on the host**. | High | `TF_TARGET` must match `[user@]host` with no leading `-`; `--` placed before operands | `test_deploy_args.sh` "option-injection target" (ssh never called) [V] |
| S2 | deploy_qemu.sh | `TF_TARGET_DIR` was interpolated into a remote shell command in single quotes: a `'` closes the quote (remote command injection). | High | absolute path of `[A-Za-z0-9._/-]`, no `..` | "dir with quote", "dir with dotdot", "relative dir" [V] |
| S3 | deploy_qemu.sh | One `TF_SSH_OPTS` was used for both `ssh` and `scp`, but the port flag is `-p` for ssh and `-P` for scp, so any port setting broke one of them. Word-splitting of the variable was unquoted. | Medium | `TF_SSH_PORT` (validated 1-65535) maps to `-p` / `-P`; `TF_SSH_OO` takes `Key=Value` tokens only, passed as `-o` | "port: ssh uses -p, scp uses -P", "bad -o token" [V] |
| S4 | deploy_qemu.sh | File operands could start with `-` or contain `:` (scp then treats `a:b` as a remote host). | Medium | file must be a readable regular file with a safe base name; absolute path used; `--` before operands | "leading-dash file name", "colon in name" [V] |
| S5 | deploy_qemu.sh | Binaries were copied without making them executable. | Low | explicit `chmod 755` on the exact files | "chmod issued" [V] |
| S6 | deploy_qemu.sh | Host-key behaviour: a rebuilt throwaway VM presents a new host key, so ssh refuses. | Info | not disabled by default. `TF_SSH_OO="StrictHostKeyChecking=accept-new UserKnownHostsFile=/dev/null"` is documented as the caller's explicit choice | "ident + -o options accepted" [V] |
| S7 | run_qemu.sh | "Is the image built?" was guessed from `[[ ! -d output ]]` ([A] in the old header). The reference documents that options are preserved in `local/options`. | Medium | the script runs `mkqnximage --type=qemu --arch=x86_64 ... --run=-h`; per [D] `--run` rebuilds only when options changed, otherwise it just runs. The old two-step with a guessed directory is gone | "start passes type/arch/extra opts then --run=-h" [V stub]; real behaviour [N] |
| S8 | run_qemu.sh | `mkdir -p $dir; cd $dir` would use any existing directory, including one with someone else's files. | Medium | refuses a non-empty directory without `local/options` | "refuses a foreign non-empty dir", "foreign directory untouched" [V] |
| S9 | run_qemu.sh | `--getip` waits for the guest, so a guest that never boots hangs the script forever. `echo "$(mkqnximage --getip)"` also hid the exit code. | Medium | `timeout` (default 180 s, `TF_GETIP_TIMEOUT`), exit 1, pointer to `output/qemu.out` | "no ip -> failure", "bad timeout" [V stub] |
| S10 | run_qemu.sh | Unknown subcommand, missing `mkqnximage`, missing identity file. | Low | exit 2 with a message | 3 checks [V] |
| S11 | run_qemu.sh | CPU count / RAM cannot be set: those options are not in the documented option list on the reference page. | Info | `TF_MKQNX_OPTS` passthrough, nothing hardcoded; verify names with `mkqnximage --help=brief` [A] | "start passes ... --cpu=2 --ram=1G" tests the passthrough only, **not** that those flags exist |
| S12 | build_qnx.sh | Warnings were invisible on the console; only a total OK/FAIL was shown. | Medium | per-binary `warnings=N errors=N` printed and logged; per-binary compile log; `TF_WERROR=1` optional | guard paths [V stub]; compile path [N] |
| S13 | build_qnx.sh | A failed rebuild left the previous binary on disk, which could be mistaken for a fresh one. | Medium | binary removed on failure | [N] (needs qcc) |
| S14 | build_qnx.sh | Variant name `gcc_ntox86_64` is a 7.x-era name. | Info | the script exits 2 unless `qcc -V` lists it | "refuses when the variant is not listed" [V stub] |
| S15 | build_qnx.sh | Empty glob of spike sources would pass `spike_*.c` literally to qcc. | Low | `nullglob` + explicit check | [V by inspection] |
| S16 | environment_check.py | Wrote a predictable `/tmp/tf_envcheck.c`: another local user could pre-create it as a symlink (CWE-377/CWE-59). | Low | `tempfile.TemporaryDirectory()` | run 3, `/tmp` holds no `tf_envcheck*` afterwards [V] |
| S17 | environment_check.py | Docstring promised `--markdown`; the flag did not exist. No probe of `mkqnximage` or `qnxsdp-env.sh`. A zero exit could be read as "QNX works". | Low | docstring corrected; probes added; `guest boot NOT TESTED` row; exit 0 documented as "qcc builds a program", nothing more | run 3 [V] |

**Evidence note for S1 and S2.** The old `deploy_qemu.sh` was not executed with hostile input (it was replaced in place and nothing was
committed). The severity comes from reading the old code and OpenSSH's documented option parsing [J]; what was verified by execution is that
the **new** script refuses those inputs before calling `ssh` or `scp` (the stub records no call).

## Checked and found fine

- Line endings: no CR in any file (`grep -rIl $'\r'`), `.gitattributes` forces LF [V]. `bash -n` passes for every script [V].
- `set -euo pipefail` is used in `run_qemu.sh`, `deploy_qemu.sh` and `build_host.sh`. `build_qnx.sh` and `validate_host.sh` use `set -uo pipefail` on purpose
  (no `-e`) so that one failing spike or one failing stage does not hide the rest; both track failures explicitly and exit non-zero. `mutation_check.sh`
  sets no options and tracks `survived` explicitly.
- No SDK path is hardcoded; `~/qnx800` appears only in diagnostics and docs.
- Current-directory assumptions: every script resolves the repository root from `$0` (`build_qnx.sh`, `validate_host.sh`, `mutation_check.sh`) or `cd`s into its own image directory (`run_qemu.sh`).
- Exit codes: 0 success, 1 operation failed, 2 usage or environment problem, consistently.

## Open items [N]

- **Execute bit.** On drvfs every file shows mode 0777; git on Windows may record 100644. Set at the first commit:
  `git update-index --chmod=+x scripts/*.sh tests/host/*.sh tests/scripts/*.sh tools/environment_check.py`.
- Image validation: `run_qemu.sh` cannot validate an image; only `mkqnximage` and a boot can. No "image OK" claim is made anywhere.
- Network: the guest address comes from `mkqnximage --getip` ([D]); how QEMU networking is wired (user-mode, tap) is not documented on the page read here.
  Not claimed.
- `scp` behaviour against the QNX `sshd`: the reference says scp and sftp can be used [D]; OpenSSH 9.6 on this host uses the SFTP protocol for `scp` by
  default. If the guest lacks `sftp-server`, the transfer fails and `scp -O` is the documented-by-OpenSSH fallback. Not tested.
- `shellcheck` was not available; run it once it is.
