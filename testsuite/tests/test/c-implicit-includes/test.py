from suite.c_utils import show_lines
from suite.context import thistest
from suite.cutils import contents_of
from suite.tutils import run_gnattest

run_gnattest("prj.gpr", ["-q"])
for name in ("api", "isolated"):
    show_lines(contents_of(f"obj/gnattest/tests/test_{name}.c"), "^// signature:")

thistest.result()
