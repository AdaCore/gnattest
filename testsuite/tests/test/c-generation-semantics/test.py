from suite.c_utils import show_test_file
from suite.tutils import run_gnattest
from suite.context import thistest

run_gnattest("prj.gpr", ["-q"])

# test_calc.c: one skeleton for 'add' (despite the forward declaration of
# 'helper'), none for the static 'helper' (uncallable from the test unit),
# none for 'declared_elsewhere'.
show_test_file("obj/gnattest/tests/test_calc.c")

# test_other_unit.c: a skeleton for 'declared_elsewhere', one for 'extra',
# defined by the switches of other_unit.c only, one for 'after_comment', under
# a directive that a comment starts the line of, and one for
# 'after_line_directive', at its line in the file despite #line.
show_test_file("obj/gnattest/tests/test_other_unit.c")

thistest.result()
