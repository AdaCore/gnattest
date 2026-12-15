from subprocess import PIPE

from suite.cutils import contents_of
from suite.c_utils import count_lines, implement
from suite.tutils import run_gnattest
from suite.context import thistest

TEST_FILE = "obj/gnattest/tests/test_calc.c"
SOURCE = "src/calc.c"

# Generate and implement the test for 'add'.
run_gnattest("prj.gpr", ["-q"])
implement(TEST_FILE, "TEST_ASSERT_EQUAL_INT(4, add(2, 2));")
saved = contents_of(TEST_FILE)

# Break the C source: the include cannot be resolved, so the translation
# unit carries an error diagnostic. Generation must be skipped and the test
# file left byte-identical, with a diagnostic on stderr.
original = contents_of(SOURCE)
with open(SOURCE, "w") as f:
    f.write('#include "no_such_header.h"\n' + original)
err = run_gnattest(
    "prj.gpr", ["-q"], output_in_baseline=False, output=PIPE, error=PIPE
).err
print(sum("skeleton generation skipped" in line for line in err.splitlines()))
if contents_of(TEST_FILE) == saved:
    print("test file untouched on parse failure")
else:
    print("ERROR: test file modified on parse failure")
    print(contents_of(TEST_FILE), end="")

# Fix the source: regeneration resumes and the user body is still there.
with open(SOURCE, "w") as f:
    f.write(original)
run_gnattest("prj.gpr", ["-q"])
print(count_lines(TEST_FILE, "TEST_ASSERT_EQUAL_INT(4, add(2, 2));"))

thistest.result()
