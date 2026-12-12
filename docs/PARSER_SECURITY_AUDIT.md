# Parser security audit (Phase B)

Scope: the control-command parser `src/core/config.c` + `include/timefence/config.h`, and the admission/removal
paths in `src/core/acct.c` it feeds. The parser is the only code that will read untrusted text
(`/dev/timefence/ctl` writes and config files). Audit date 2026-12-08, host only, gcc 13.3.0.

Evidence tags: **[V]** verified by execution on the host, **[S]** verified by reading/grepping the source,
**[J]** engineering judgement, **[N]** not tested.

## Verdict

| Item | Result |
|---|---|
| Critical findings | 0 |
| High findings | 1 (F5), **fixed** |
| Medium findings | 2 (F1, F2), **fixed** |
| Low findings | 2 (F3, F4), **fixed** |
| Informational | 4 (I-1 .. I-4), documented, not all fixed (see below) |
| Tests | 5 suites, all pass, 0 sanitizer reports [V] (`results/host/validation_summary.md`) |
| Mutation check | 18 of 18 mutants killed, includes one mutant per fix [V] (`results/host/mutation.log`) |
| External independent review (`/audit`, deep) | **NOT DONE.** Trust-boundary input is a Gate-A item under the AQG policy; sending code to third-party auditors needs the user's authorisation. Required before the first commit. |

This is an in-session self-audit by the author of the code. It is not an independent review and not a
certification. The parser has never run on QNX; nothing here says anything about QNX behaviour.

## Does the parser execute commands or evaluate expressions? No [S][V]

- `grep` of `src/core`, `src/common`, `include` for `system popen exec* fork getenv setenv strtok sscanf atoi
  strtol strtoull strtod gets strcpy strcat sprintf alloca malloc calloc realloc free fopen open dlopen`:
  **no match**. The only `<string.h>` calls are `memcpy` (2 sites, lengths bounded before the call), `strlen`, `strcmp`,
  `memset`, and `snprintf` (always with the caller's buffer size).
- Numbers are parsed by hand (`tf_parse_pct_bp`, `tf_parse_duration_ns`, `parse_pid`): digits only, explicit
  overflow checks, no locale-dependent `ctype`, no `strtol`.
- No mutable global or static state: `nm` on the core objects lists no `b B d D c C` symbols [V]. The parser
  is therefore re-entrant by construction; this is **argued from that evidence, not race-tested** (TSan unusable here [N]).
- Names are the only identifier that could reach a command line later, and they are restricted to `[A-Za-z0-9_-]`,
  1-15 chars, not starting with `-` (F4).

## Findings

Each finding has a regression test written before the fix (RED), and a mutant that removes the fix and must be
killed (reproducible with `tests/host/mutation_check.sh`).

RED evidence, stated exactly: before the fixes the new suite ran 851 checks with **575 failures**
(recorded in the session). Only the F1 failing lines survived in the saved transcript
(`test_parser_audit.c:268` and `:270`: `tf_cmd_parse_buf(...) returned 0, expected -1 (TF_EINVAL)`); the
per-check breakdown for F2-F5 was not retained. The reproducible evidence that each regression test detects its bug is the
mutation run below, where removing each fix is caught.

### F1: embedded NUL silently truncated a length-delimited command, Medium

- Affected: `tf_cmd_parse_buf()` (the entry point a resource manager would use, since `write()` data is length-delimited, not terminated).
- Reproduction. Verified RED (returned `TF_OK`, expected `TF_EINVAL`): `"remove AI\0budget=5"` and
  `"create AI budget=20 window=10ms\0junk"`. Also covered by the same test but with no surviving RED output:
  `"\0remove AI"` and `"remove AI\0"` (trailing NUL).
- Impact: [J] the sender and the parser disagree about what was sent. A command is acted on while the rest is
  ignored (CWE-158 / CWE-20). No memory-safety impact.
- Fix: every byte of `[0, len)` is checked first; NUL yields `TF_EINVAL` with `"NUL byte in command at offset N"`.
- Regression tests: `f1_embedded_nul_rejected`, `f1_unterminated_buffer` (exact-size heap buffer, every prefix of a valid
  command, `len` = `SIZE_MAX`, `NULL` with non-zero `len`; ASan would flag any read past `len`).
- Mutant: "NUL byte no longer rejected": KILLED [V].

### F2: control and non-ASCII bytes accepted and echoed in error text, Medium

- Affected: `tf_cmd_parse_buf()`, `tf_cmd_parse()`, and `fail()` which echoes the offending token into `err`.
- Reproduction: `"\x1b[31mremove AI"`, `"remove AI\x7f"`, `"remove \xc3\xa9"`, and all 255 non-NUL byte values outside
  printable ASCII + space/TAB/CR/LF at three positions each (inside a name, leading, inside a value).
- Impact: [J] an unprivileged writer to the control file could put terminal escape sequences or log-forging
  newlines into error text that a CLI or log later prints (CWE-117 / CWE-150).
- Fix: `byte_legal()` allows only `0x21-0x7e`, space, TAB, CR, LF; everything else is rejected before tokenising
  with `"illegal byte 0x%02x at offset %zu"` (the byte is printed as hex, never raw).
- Regression tests: `f2_control_bytes_rejected` (255 × 3 inputs), `f2_error_text_is_printable`.
- Mutant: "control bytes no longer rejected": KILLED [V].

### F3: failed parse could leave partial output, Low

- Affected: `tf_cmd_parse_buf()` / `parse_validated()`.
- Reproduction: `"create AI budget=20 window=bogus"` (name and budget were already written into `out` when the
  window failed), `"create A budget=1 window=1ms mode=turbo"`, `"join AI pid=0"`.
- Impact: [J] a caller that forgets to check the status would act on a half-filled command (CWE-456 / CWE-665). Defence in depth.
- Fix: `out` is zeroed on entry and again on any failure; `TF_CMD_NONE == 0` is a deliberately invalid kind.
- Regression test: `f3_failure_clears_output` (byte-compares `out` with all-zero after each failure, starting from `0xFF` fill).
- Mutant: "failed parse leaves partial out": KILLED [V].

### F4: names could start with `-`, Low (latent)

- Affected: `tf_name_valid()` (`src/core/acct.c`), reached from the parser and from the engine.
- Reproduction: `"create -rf budget=1 window=1ms"`, `"remove --force"`, `"remove -"`, `tf_acct_create(a, "-rf", ...)`.
- Impact: [J] latent option injection (CWE-88) if a partition name is ever put into a command line or passed to another tool.
  Nothing does so today.
- Fix: a name starting with `-` is invalid, in the engine as well as the parser (the engine must not trust its caller).
- Regression test: `f4_leading_dash_name`. Mutant: "leading '-' name allowed": KILLED [V].

### F5: removing a partition that still had members, High (latent until the governor exists)

- Affected: `tf_acct_remove()`.
- Reproduction: create a partition, join a pid, `remove`: the partition was dropped with the member still enrolled.
- Impact: [J] a governor that demoted the member's threads would have no partition left from which to restore them,
  so an authorised `remove` could strand an enrolled workload at the demoted priority (availability of the managed
  workload, CWE-404 / CWE-672). Triggered by any caller allowed to write the control file; hence High.
  Graded "latent" because no governor exists yet.
- Fix: `tf_acct_remove()` returns the new `TF_EBUSY` ("busy (still has members)") while `nmembers > 0`. The governor
  must restore priorities and remove members first.
- Regression test: `f5_remove_with_members_refused`. Mutant: "remove ignores members": KILLED [V].

### Informational

- **I-1 partition ids are reused immediately (characterised, NOT fixed).** An id held by a pulse or timer for a
  removed partition silently addresses the next partition created in that slot. Pinned by
  `characterise_partition_id_reuse`. Governor rule needed: disarm every timer of a partition before removing it (members
  already gone thanks to F5), or add a generation counter. Decision deferred to the governor design.
- **I-2 a budget smaller than one clock tick is accepted (characterised, NOT changed).** The arming plan floors each
  share at the tick, so such a partition always overshoots by design. Pinned by `characterise_sub_tick_budget_is_accepted`.
  `docs/LIMITATIONS.md` says so.
- **I-3 zero-nanosecond budgets.** `tf_acct_create` / `tf_acct_modify` reject a rounded-down `budget_ns == 0`
  (`TF_ERANGE`). The guard existed but no test exercised it until `zero_ns_budget_rejected` was written in this audit.
- **I-4 unreachable defensive returns.** gcov shows exactly three never-executed lines out of 462 in the core:
  `acct.c:139` and `acct.c:175` (`tf_budget_ns()` failing after `tf_budget_validate()` already excluded every overflow)
  and `config.c:156` (`allowed_keys()` fallthrough for an out-of-range enum). They are kept deliberately and commented
  `defensive` in the source. They are not dead-code claims about reachable behaviour.

## What was tested [V]

| Class | Where | Notes |
|---|---|---|
| Table-driven numeric parsing | `test_parser_audit.c` (pct, duration, pid tables) | exact boundaries: 0, max, max+1, uint64 overflow, leading zeros, signs, whitespace, non-ASCII digits (U+FF15, U+0665), `NaN`, `inf` |
| Length and token limits | same | `TF_CMD_MAX_LEN-1` ok, `TF_CMD_MAX_LEN` rejected, `SIZE_MAX`, 8-token cap, multi-command lines rejected |
| Invalid input | same + `test_config.c` | unknown command/key, duplicate key, wrong key for command, empty value, `=5`, missing name |
| Engine atomicity | `EXPECT_REJECTED_NO_CHANGE` | every rejected engine call is compared byte-for-byte with a snapshot |
| Admission arithmetic | `two_pending_increases_cannot_overcommit`, `pending_decrease_frees_capacity_only_after_roll`, `modify_replaces_pending` | |
| NULL arguments | `null_arguments_are_rejected` | engine API and parser |
| Property tests | `test_properties.c` | seeded xorshift64*; 200000 iterations per property in `make test`, 2000000 in `make fuzz`, 1000000 in the validation run (seed 20261208). Properties: raw bytes, NUL-terminated vs length-delimited agreement, generator round-trip against a model, mutated commands, random engine operations with invariants |
| Sanitizers | all test binaries | `-fsanitize=address,undefined -fno-sanitize-recover=all` |
| Coverage | gcov, `scripts/validate_host.sh` | budget.c 100% lines, acct.c 99.10%, config.c 99.54% (remaining lines are I-4) |

## What was NOT done [N]

- **No coverage-guided fuzzing.** `clang`/libFuzzer, AFL++ and valgrind are not installed on this host and nothing was
  installed for this audit. `test_properties.c` is a deterministic seeded generator and must not be called a fuzzer.
- **No ThreadSanitizer run** (link test failed on this host). Thread-safety is by contract: the engine is single-threaded;
  the parser has no shared state [S].
- **No test on QNX.** The real input path (`resmgr` write handler, permissions on the control node) does not exist yet.
  Who may write the control node, and how large a write the resmgr hands to the parser, are design items for the governor.
- **No independent `/audit` yet** (see Verdict).

## Security-review decision (AQG `aqg-security-review`, pasted by hand)

```yaml
security_review:
  surfaces_audited: [input]
  owasp_findings:
    - category: A05_injection   # 2025 baseline; log/terminal injection via echoed bytes
      severity: MEDIUM
      pattern: untrusted bytes echoed into error text
      evidence: src/core/config.c:328-333
      fix: byte whitelist before tokenising; bytes echoed as hex only
  cwe_findings:
    - {cwe: CWE-158, severity: MEDIUM, evidence: src/core/config.c:322-327}
    - {cwe: CWE-117, severity: MEDIUM, evidence: src/core/config.c:328-333}
    - {cwe: CWE-456, severity: LOW,    evidence: src/core/config.c:309-310,336-338}
    - {cwe: CWE-88,  severity: LOW,    evidence: src/core/acct.c (tf_name_valid)}
    - {cwe: CWE-404, severity: HIGH,   evidence: src/core/acct.c (tf_acct_remove)}
  secure_defaults:
    - {layer: input_validation, library: none (C stdlib only), anti_pattern_avoided: strtol/sscanf/strtok/locale ctype}
  defense_in_depth:
    input: [length cap, byte whitelist, token cap, per-key validation, engine re-validates names]
  decision: accept   # for the in-session checklist layer only
  decision_reason: all Critical/High fixed with regression tests; deep external /audit still required before commit
  audit_id: null
```

`accept` here covers the in-session checklist layer only. Semgrep was not run (no semgrep tool is available in this
session and nothing was installed) and the external `/audit` (deep) has not been run: both remain open before any commit.
