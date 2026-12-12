#!/usr/bin/env python3
import pathlib
import os
import shlex
import shutil
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parents[1]
GOVERNOR = ROOT / "src/core/governor.c"
ACCOUNTING = ROOT / "src/core/acct.c"
TEST = ROOT / "tests/test_governor.c"
CORE = [
    "src/core/budget.c",
    "src/core/acct.c",
    "src/core/config.c",
    "src/core/governor.c",
    "src/common/utils.c",
]
CFLAGS = [
    "-std=c11", "-O1", "-g", "-Wall", "-Wextra", "-Wpedantic", "-Werror",
    "-Wconversion", "-Wshadow", "-Wstrict-prototypes", "-Wmissing-prototypes",
    "-Wno-missing-prototypes",
    *([] if os.environ.get("TF_TEST_NO_SANITIZERS") == "1" else [
        "-fsanitize=address,undefined", "-fno-sanitize-recover=all", "-fno-omit-frame-pointer",
    ]),
    "-Iinclude",
]
COMPILER = os.environ.get("CC", "gcc")
COMPILER_FLAGS = shlex.split(os.environ.get("CC_FLAGS", ""))


def run_mutation(name, source_path, old, mutant, targeted_test):
    original = source_path.read_text(encoding="utf-8")
    if original.count(old) != 1:
        raise SystemExit(f"{name}: mutation anchor must occur exactly once")

    with tempfile.TemporaryDirectory(prefix="tf-s1-mutant-") as temp:
        mutant_source = pathlib.Path(temp) / f"{source_path.stem}_mutant.c"
        binary = pathlib.Path(temp) / "test_governor_mutant"
        mutant_source.write_text(original.replace(old, mutant), encoding="utf-8")
        sources = [ROOT / item for item in CORE if ROOT / item != source_path]
        command = [
            COMPILER, *COMPILER_FLAGS, *CFLAGS, "-o", str(binary), str(TEST), *map(str, sources),
            str(mutant_source),
        ]
        built = subprocess.run(command, cwd=ROOT, text=True, capture_output=True)
        if built.returncode != 0:
            print(built.stdout, end="")
            print(built.stderr, end="")
            raise SystemExit("mutant strict build failed; mutation result is invalid")

        run = subprocess.run([str(binary)], cwd=ROOT, text=True, capture_output=True)
        output = run.stdout + run.stderr
        if run.returncode == 0:
            raise SystemExit(f"surviving mutant: {name}")
        if targeted_test not in output:
            print(output[-4000:])
            raise SystemExit(f"{name}: mutant failed outside the targeted regression")
        print(f"KILLED: {name} is detected by {targeted_test}.")


def main():
    run_mutation(
        "moving an active CPU deadline later",
        GOVERNOR,
        "if (expired || desired >= m->cpu_deadline_ns) {",
        "if (expired || desired <= m->cpu_deadline_ns) {",
        "rollover_does_not_postpone_late_unexpired_cpu_deadline",
    )
    run_mutation(
        "discarding carried rollover debt",
        ACCOUNTING,
        "p->debt_ns = s.overshoot_ns;",
        "p->debt_ns = 0;",
        "delayed_pulse_preserves_overrun_debt_across_rollover",
    )
    print("Mutation scope: isolated candidate sources only; frozen product sources and evidence were not edited.")


if __name__ == "__main__":
    main()
