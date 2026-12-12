# CI-0 integrity report

Method (same for BEFORE and AFTER): from the `timefence` repo root, `find . -type f -not -path './.git/*'`, SHA-256 of every file, normalised to `hash  ./path`, sorted with `LC_ALL=C`. BEFORE was taken at 2026-12-10T14:04:01Z (before any CI-0 file existed); AFTER was taken after all scripts, tests, fixtures and all documents except this report were final. Nothing was committed, pushed, staged or published.

## Result

| Check | Result |
|---|---|
| Files in BEFORE snapshot | 1180 |
| Files in AFTER snapshot | 1208 (= 1180 + 28) |
| BEFORE files that are **changed** | **0** |
| BEFORE files that are **deleted** | **0** |
| New files | **28**, every one under `results/qnx-gate/2026-12-10_product_rc1/codelab_investigation/ci0/` |
| New files outside `…/ci0/` | **none** |
| Frozen evidence (`results/**` apart from `…/ci0/`): hashes | unchanged (all 1028 BEFORE entries identical; the 28 added entries are the ci0 files) |
| Production source `src/` (9 files), `include/` (5 files) | **hashes identical** |
| `docs/` (23), `tests/` (30), `scripts/` (15), root files, `.aqg/` | hashes identical |
| Earlier investigation documents (`CODELAB_RESEARCH.md`, `QNX_PROFILING_STRATEGY.md`, `APPROVAL_REQUESTS.md`, prepared target scripts) | hashes identical (not modified; the recipe correction is recorded in `CI0_DESIGN.md` only) |
| `git status --short` | 14 entries before and after, same entries (all `??`); no commits exist (`main` has no commits) |
| Thresholds / status string | not touched ("NOT RELEASE-READY. BLOCKED BY S1/S2 AND REMAINING VALIDATION GAPS." is unchanged) |

Expected difference explained: the 28 new files are the CI-0 deliverables, their host tests and fixtures, and the compile-only build output. There is no unexpected difference.

## Created files (28 before this report, plus this report = 29)

Paths are relative to `…/codelab_investigation/ci0/`.

| File | Bytes | SHA-256 |
|---|---:|---|
| `CI0_APPROVAL_REQUESTS.md` | 19016 | `592c0037484bac7179789cbacc0437028bd9e71c16ae356de97470e9d4519e6f` |
| `CI0_DESIGN.md` | 24610 | `5e6d772d633f8f7d67a971260b33e0d2c4894c88a7c263eec8ff5b00374aac40` |
| `CI0_DRY_RUN_OUTPUT.md` | 16992 | `e16c94ddc0833a52984cd73c95c67c0c76f34b631a08a6396d592aa131c0b5fe` |
| `CI0_HOST_TEST_RESULTS.md` | 16178 | `425459cc6ad7b3e038c57f2630a544840ec0a15f78551f15a5adffbd571d2064` |
| `build/build_console.txt` | 841 | `27062bb7ce9d2e3465105d8d4c551e2bb96fbbb2025271e64d783877dac7d6ee` |
| `build/instr_query` | 19968 | `616d0be06fd23edd80cb27f6185c49024f2087c04741c8bd64326aa5fcb5cb68` |
| `build_ci0.ps1` | 3353 | `e21d25c90c76f7e0f0a0784832b173eb840c4b620c345d3f75a5421e60fa0841` |
| `ci0_host.sh` | 10015 | `2d201e4ec8ec1b3c1412d5d2b6cc2577b1e4973318203c7b19425c29f5eab832` |
| `instr_query.c` | 3135 | `97941e3633461cf04f2888022e94c45b995b68fbf6f047b55aed692142a32a4a` |
| `instrumentation_query.sh` | 6085 | `12d96e9e070225c21f951b1cd123e71acab03e0b8b9bc42b7cf71bae1366189a` |
| `iq_core.h` | 4165 | `4bc6612af1f74403d9aa518d2cd2f006e54fa6c7f4f371dabca14c862e9821cc` |
| `run_host_tests.sh` | 1450 | `2308146e259bb1e04c15424865f19995e8f26801fc13263ad52a3ec990f35836` |
| `tests/fixtures/fakebin/instr_query` | 999 | `6782420dd30f4d127ce1f7d1ed98d7785e528ec7b35c35aacf158466385e25de` |
| `tests/fixtures/fakebin/probe` | 464 | `1677ed539eb8975e43e667a361750e9271a4c1cc0d679692ff5f53c44573f1a9` |
| `tests/fixtures/fakebin/tracelogger` | 1038 | `9b9685875949e351251c1d4423a069fcb55094e48750f913f63a4a41fe2a303e` |
| `tests/fixtures/iq_host_stub.h` | 1509 | `012523541f653967dc95da390034968c662f6f609c386703b9540179e8a5209b` |
| `tests/fixtures/shims/cp` | 192 | `0b8c5fc512986bcd4cab39ba5c2df7287170b50dbf240e9fcab7e0387ccd423f` |
| `tests/fixtures/shims/id` | 159 | `a8f8377c2cec1a568ed98aec7c117d7cd5e5357484607328d455d856bf6603b4` |
| `tests/fixtures/shims/on` | 240 | `404840b2837ffcd334bacf17b9de0a3a18ac357cd30b629fd3c6f1708fe5a7bd` |
| `tests/fixtures/shims/pidin` | 607 | `1dad9c69dd30be6cf3328a111ac0f9e6db841caba19834e835320069bdf2628f` |
| `tests/fixtures/shims/scp` | 841 | `399eb4b8bef675972a5818d8c57ca85f291f4be4aaebdcdfbc9f8fa58b88aef2` |
| `tests/fixtures/shims/sleep` | 224 | `5fb4134eb04dbb5ccdbdf91b5e723af7f3c47c0cf172d6e44963facd655506eb` |
| `tests/fixtures/shims/ssh` | 694 | `7c1d2f532581826f4fe583adf402eb23a178029ea801069c7839aee727b9b041` |
| `tests/mutation_check_ci0.sh` | 26565 | `70318274fb1a469027c5076622942126ca2d8791cb3da3e44a7955e0333e4108` |
| `tests/test_ci0_scripts.sh` | 48807 | `0e91d6d436444230e83f930695fbbb22ae3e612855d226c75861aa1ec09d5887` |
| `tests/test_instr_query_stub.sh` | 5689 | `187db35fe3d0c3849deb6a9c5e03c73c741c9f770faf07f5a57cbd7a72ca6e84` |
| `tests/test_iq_core.c` | 5597 | `a9014c812b844b6c53f10fdf92434c4022bf7490f6057fd55728ab276c3aa3da` |
| `trace_wrapper.sh` | 21363 | `6f811ecedcfbc48797c22034b2544c743e712753e2eb8eb3a574cc5c6e4cf63b` |

`build/instr_query` is the qcc compile-only ELF. It was **never executed** (not on the host, which cannot run a QNX ELF, and not on any target) and never copied anywhere.

## Outside the repository

| Area | What happened | State now |
|---|---|---|
| `C:\tf-qnx\build\ci0_20261210142925` | compile-only build stage directory created by `build_ci0.ps1` (source copy, qcc object/ELF output) | left in place; new, no existing path overwritten |
| WSL `/tmp/…` | one `mktemp` directory per host test run; each run printed `TEMP_DIR_REMOVED=yes` | removed by the tests themselves |
| Session scratchpad `…\scratchpad\ci0\` | BEFORE/AFTER snapshots, mutation logs, capture helpers | session-local, outside the repo |
| SDK / `C:\tf-qnx\vbox\output\build` / earlier scripts | read only | not modified |

## What was never done

* No VM or guest was started, stopped, cloned, modified, connected to or contacted. No ssh/scp was run (the ssh/scp that tests call are fake shims).
* `timefenced`, the governor, `tracelogger` (real), `traceprinter` against trace data, and any stress workload were never started. One disclosure: `traceprinter.exe -h` (host usage text, no trace data, no target) was invoked once earlier to read its documented options.
* No package, SDP or licence was installed; no Windows/Hyper-V/WSL/VirtualBox/BCD configuration was changed.
* No blocker (S1, S2, S9, S11) was marked resolved; no frozen result, threshold or production file was changed.
