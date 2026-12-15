import re

from suite.cutils import contents_of

NOT_IMPLEMENTED = 'TEST_FAIL_MESSAGE("Test not implemented.");'


def implement(test_file: str, body: str, count: int = -1):
    """
    Replace the body of the first `count` unimplemented skeletons of
    test_file with `body`. A negative count replaces all of them.
    """
    src = contents_of(test_file)
    with open(test_file, "w") as f:
        f.write(src.replace(NOT_IMPLEMENTED, body, count))


def show_test_file(filename: str):
    print(contents_of(filename), end="", flush=True)


def show_lines(text: str, pattern: str):
    """Print the lines of text that match the `pattern` regular expression."""
    for line in text.splitlines():
        if re.search(pattern, line):
            print(line, flush=True)


def count_lines(filename: str, pattern: str) -> int:
    """Return how many lines of filename contain `pattern`, like grep -c."""
    return sum(pattern in line for line in contents_of(filename).splitlines())
