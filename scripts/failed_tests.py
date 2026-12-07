#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Prints the tests that failed in an Xcode result bundle, one per line, as `xcodebuild
-only-testing:` takes them (`MumcordUITests/AboutFlowUITests/testTheVersionIsShown`).

    scripts/failed_tests.py ios/build/TestResults-core.xcresult

CI (.github/workflows/ci-ios.yml) runs the failed tests of every test group once more on a fresh
runner. Exits with 2 when the bundle cannot be read, so that a broken run is not mistaken for one
without failures.
"""

import json
import subprocess
import sys

URL_PREFIX = "test://com.apple.xcode/"


def failed_tests(node):
    """The identifiers of the failed test cases at and below this node of the result tree."""
    if node.get("nodeType") == "Test Case":
        url = node.get("nodeIdentifierURL", "")
        if node.get("result") == "Failed" and url.startswith(URL_PREFIX):
            # test://com.apple.xcode/<project>/<bundle>/<class>/<method>
            parts = url[len(URL_PREFIX):].split("/")
            if len(parts) >= 4:
                yield "/".join(parts[1:4])
        return
    for child in node.get("children", []):
        yield from failed_tests(child)


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: scripts/failed_tests.py <result bundle>")
    run = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", sys.argv[1]],
        capture_output=True,
        text=True,
    )
    if run.returncode != 0:
        sys.stderr.write(run.stderr)
        sys.exit(2)
    tree = json.loads(run.stdout)
    found = set()
    for node in tree.get("testNodes", []):
        found.update(failed_tests(node))
    for test in sorted(found):
        print(test)


if __name__ == "__main__":
    main()
