import os
import shutil
from pathlib import Path

from suite.tutils import run_gnattest
from suite.context import thistest


def ls(directory):
    for name in sorted(os.listdir(directory)):
        print(name)


# With --no-subprojects: only the root project's C unit gets a test file.
run_gnattest("prj.gpr", ["-q", "--no-subprojects"])
ls("obj/gnattest/tests")
thistest.fail_if(
    Path("sub/obj/gnattest/tests/test_str_util.c").exists(),
    "generated a test for the excluded subproject",
)
shutil.rmtree("obj")
shutil.rmtree("sub/obj", ignore_errors=True)

# Without: the subproject's unit is processed too, and (like Ada) its test
# lands under the subproject's own object directory.
run_gnattest("prj.gpr", ["-q"])
ls("obj/gnattest/tests")
ls("sub/obj/gnattest/tests")

for switch, root_dir, sub_dir in (
    (f"--tests-root={Path('shared').resolve()}", "shared/src", "shared/sub/src"),
    ("--tests-root=relative", "obj/relative", "sub/obj/relative"),
    ("--subdirs=beside", "src/beside", "sub/src/beside"),
):
    run_gnattest("prj.gpr", ["-q", switch])
    for path in (Path(root_dir, "test_calc.c"), Path(sub_dir, "test_str_util.c")):
        thistest.fail_if(not path.is_file(), f"{switch}: missing {path}")

for root, dest in (
    (Path("mixed-absolute").resolve(), Path("mixed-absolute")),
    ("relative", Path("mixed-obj/relative")),
):
    run_gnattest("mixed.gpr", ["-q", "--no-subprojects", f"--tests-root={root}"])
    for path in (dest / "src/test_calc.c", dest / "ada/numbers-test_data.ads"):
        thistest.fail_if(not path.is_file(), f"missing {path}")

excluded_test_dir = Path("sub/obj/selected").resolve()
run_gnattest(
    "prj.gpr",
    [
        "-q",
        "--no-subprojects",
        "--tests-root=selected",
        f"--harness-dir={excluded_test_dir}",
    ],
)

thistest.result()
