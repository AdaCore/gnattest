from suite.cutils import contents_of
from suite.c_utils import show_lines
from suite.tutils import run_gnattest
from suite.context import thistest

run_gnattest("prj.gpr", ["-q"])

show_lines(
    contents_of("obj/gnattest/tests/test_calc.c"), r"^(#include|// (signature|source):)"
)

thistest.result()
