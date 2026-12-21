from suite.context import thistest
from suite.tutils import build_harness, run_gnattest

run_gnattest("build.gpr", ["-q", "--gen-test-vectors"])
build_harness("obj/gnattest/harness/test_driver.gpr", ["-q"])

thistest.result()
