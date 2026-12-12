#!/bin/bash
# Syntax-only (-fsyntax-only) checks of the DRAFT F1 header/core, with the project's own warning flags. Nothing is linked or run.
SPW='/mnt/c/Users/prajw/AppData/Local/Temp/claude/s/934952002568/scratchpad/f1/b'
cd '/mnt/c/Users/prajw/OneDrive/Desktop/QNX GLOBAL/timefence' || exit 9
FLAGS="-std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror -Wconversion -Wshadow -Wstrict-prototypes -Wmissing-prototypes -fsyntax-only"
echo "== core: draft src/core/governor.c"
gcc $FLAGS -I "$SPW/include" -I include "$SPW/src/core/governor.c"; echo "rc=$?"
for t in tests/host/test_governor.c tests/host/sim_enforcement.c; do
  echo "== existing test: $t compiled against the DRAFT governor.h"
  gcc $FLAGS -I "$SPW/include" -I include -I tests/host "$t"; echo "rc=$?"
done
echo "== control: same tests against the UNMODIFIED headers"
for t in tests/host/test_governor.c tests/host/sim_enforcement.c; do gcc $FLAGS -I include -I tests/host "$t"; echo "$t rc=$?"; done
