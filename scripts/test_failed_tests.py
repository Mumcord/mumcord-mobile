# SPDX-License-Identifier: AGPL-3.0-only
"""Tests of scripts/failed_tests.py: python3 -m unittest discover -s scripts -p 'test_*.py'"""

import unittest

import failed_tests as f


def case(name: str, result: str, bundle: str = "MumcordUITests", cls: str = "AboutFlowUITests") -> dict:
    return {
        "nodeType": "Test Case",
        "name": f"{name}()",
        "nodeIdentifierURL": f"test://com.apple.xcode/Mumcord/{bundle}/{cls}/{name}",
        "result": result,
        # A failed case has its failure messages as children; they are no test cases.
        "children": [{"nodeType": "Failure Message", "name": "XCTAssertTrue failed"}],
    }


def plan(*cases: dict) -> dict:
    return {
        "nodeType": "Test Plan",
        "result": "Failed",
        "children": [{"nodeType": "UI test bundle", "children": [{"nodeType": "Test Suite", "children": list(cases)}]}],
    }


class FailedTestsTest(unittest.TestCase):
    def test_only_failed_cases_are_named_as_only_testing_takes_them(self):
        tree = plan(
            case("testTheVersionIsShown", "Failed"),
            case("testTheLicenceOpens", "Passed"),
            case("testOnAPhoneThatDoesNotSwitch", "Skipped"),
            case("testTokens", "Failed", bundle="MumcordTests", cls="DesignTokenTests"),
        )
        self.assertEqual(
            sorted(f.failed_tests(tree)),
            ["MumcordTests/DesignTokenTests/testTokens", "MumcordUITests/AboutFlowUITests/testTheVersionIsShown"],
        )

    def test_a_case_without_an_identifier_url_is_left_out(self):
        tree = plan({"nodeType": "Test Case", "result": "Failed", "name": "testSomething()"})
        self.assertEqual(list(f.failed_tests(tree)), [])

    def test_a_run_without_failures_names_none(self):
        self.assertEqual(list(f.failed_tests(plan(case("testA", "Passed")))), [])


if __name__ == "__main__":
    unittest.main()
