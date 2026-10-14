from pathlib import Path

from suite.cutils import contents_of
from suite.c_utils import implement, show_lines, show_test_file
from suite.tutils import run_gnattest
from suite.context import thistest

TEST_FILE = "obj/gnattest/tests/test_calc.c"
END_MARKER = "// END GENERATED CODE\n"

run_gnattest("prj.gpr", ["-q"])

# Add user content in the prelude tail (between the prelude marker block and
# the first per-function section) and implement the skeleton using it.
src = contents_of(TEST_FILE)
with open(TEST_FILE, "w") as f:
    f.write(
        src.replace(
            END_MARKER,
            END_MARKER
            + "\n// user helper, must survive regeneration\n"
            + "static int twice(int x) { return 2 * x; }\n",
            1,
        )
    )
implement(TEST_FILE, "TEST_ASSERT_EQUAL_INT(twice(21), add(21, 21));")

# Regenerate with unchanged sources: user content must survive.
run_gnattest("prj.gpr", ["-q"])
show_test_file(TEST_FILE)

# Regenerate once more: the file must be byte-identical.
saved = contents_of(TEST_FILE)
run_gnattest("prj.gpr", ["-q"])
if contents_of(TEST_FILE) == saved:
    print("regeneration is idempotent")
else:
    print("ERROR: file changed on regeneration without source changes")
    show_test_file(TEST_FILE)

source = Path("src/calc.c")
definition = source.read_bytes()
for contents in (b'#include "calc.h"\n', definition):
    source.write_bytes(contents)
    run_gnattest("prj.gpr", ["-q"], output_in_baseline=False)
    show_lines(contents_of(TEST_FILE), r"TEST\(calc, add\)|TEST_(ASSERT|FAIL)")

thistest.result()
