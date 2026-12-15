import os
from subprocess import PIPE, STDOUT

from suite.c_utils import show_lines
from suite.tutils import run_gnattest
from suite.context import thistest

# Run without -q to see the warnings for skipped sources.
out = run_gnattest("prj.gpr", output_in_baseline=False, output=PIPE, error=STDOUT).out
show_lines(out, r"\(c\)")
show_lines(out, r"\(cpp\)")

for name in sorted(os.listdir("obj/gnattest/tests")):
    print(name)

thistest.result()
