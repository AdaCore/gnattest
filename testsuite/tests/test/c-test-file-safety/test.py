"""
Check that regenerating C tests never loses or mixes up test code: sources
whose test files would collide, a declaration seen with its definition,
functions a test cannot call, a prelude the user replaced, damaged markers,
and test files whose unit is gone or only out of the run.
"""

import os
from pathlib import Path

from suite.c_utils import implement, show_lines
from suite.cutils import contents_of
from suite.tutils import run_gnattest
from suite.context import thistest

TESTS = os.path.join(os.getcwd(), "tests")
K_TEST = os.path.join(TESTS, "test_k.c")
ARGS = ["-q", f"--tests-dir={TESTS}"]


def show_tests(title):
    print(f"== {title}")
    print(sorted(f for f in os.listdir(TESTS)))


# foo-bar.c and foo_bar.c would share test_foo_bar.c: the second is refused.
# k.c gets one test per external definition: cnt once despite its prototype,
# no test for helper, static through its prototype.
run_gnattest("prj.gpr", ARGS)
show_tests("generated")
show_lines(contents_of(K_TEST), r"^TEST\(")

# The user replaced the generated prelude with their own includes: the tests
# keep their markers and bodies.
implement(K_TEST, "TEST_ASSERT_EQUAL_INT(3, cnt(3)); /* my body */", 1)
src = contents_of(K_TEST)
start = src.index("// BEGIN GENERATED CODE")
end = src.index("// END GENERATED CODE", start) + len("// END GENERATED CODE\n")
with open(K_TEST, "w") as f:
    f.write(src[:start] + '#include "gnattest_unity.h"\n' + src[end:])
run_gnattest("prj.gpr", ARGS)
print("== after replacing the prelude")
show_lines(contents_of(K_TEST), r"^TEST\(|my body|function-hash")

# A damaged END marker: the file is left as it is.
kept = contents_of(K_TEST)
damaged = kept.replace("// END GENERATED CODE\nTEST(k, cnt)",
                       "// END GENERATED COD\nTEST(k, cnt)")
with open(K_TEST, "w") as f:
    f.write(damaged)
run_gnattest("prj.gpr", ARGS)
thistest.fail_if(contents_of(K_TEST) != damaged, "damaged file rewritten")

handwritten = b"void custom_test(void) {}\n"
Path(K_TEST).write_bytes(handwritten)
run_gnattest("prj.gpr", ARGS, output_in_baseline=False)
thistest.fail_if(Path(K_TEST).read_bytes() != handwritten, "handwritten file rewritten")

with open(K_TEST, "w") as f:
    f.write(kept)

# A run without the subproject keeps its tests in the shared directory.
run_gnattest("prj.gpr", ARGS + ["--no-subprojects"])
show_tests("without the subproject")

# A unit that is gone has its test file set aside, with its body.
source = Path("src/k.c")
original = source.read_bytes()
source.unlink()
run_gnattest("prj.gpr", ARGS)
show_tests("k.c removed")
show_lines(contents_of(K_TEST + ".stale"), r"my body")

archive = Path(K_TEST + ".stale")
first = archive.read_bytes()
source.write_bytes(original)
run_gnattest("prj.gpr", ARGS, output_in_baseline=False)
implement(K_TEST, "TEST_ASSERT_TRUE(1); /* second body */", 1)
second = Path(K_TEST).read_bytes()
source.unlink()
run_gnattest("prj.gpr", ARGS, output_in_baseline=False)
thistest.fail_if(archive.read_bytes() != first, "first archived test changed")
thistest.fail_if(
    Path(K_TEST + ".stale.1").read_bytes() != second, "second archived test changed"
)

thistest.result()
