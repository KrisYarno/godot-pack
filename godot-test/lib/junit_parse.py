#!/usr/bin/env python3
# junit_parse.py -parse JUnit XML from GUT into JSON for godot-pack-test.
#
# Reads a JUnit-style results.xml (as produced by `gut_cmdln.gd
# -gjunit_xml_file=...`) and prints a machine-readable JSON summary on
# stdout. The wrapper consumes this to generate human-readable output
# and to decide the exit code.
#
# Usage:
#     python junit_parse.py <path-to-results.xml>
#
# Output format:
#     {
#       "overall_result": "PASS" | "FAIL",
#       "total_tests": int,
#       "total_passed": int,
#       "total_failed": int,
#       "total_skipped": int,
#       "total_time_s": float,
#       "suites": [
#         {
#           "name": str,
#           "tests": int, "failures": int, "skipped": int, "time_s": float
#         },
#         ...
#       ],
#       "failures": [
#         {
#           "suite": str, "name": str, "time_s": float, "assertions": int,
#           "message": str, "details": str
#         },
#         ...
#       ],
#       "skipped": [
#         {"suite": str, "name": str, "message": str, "details": str}, ...
#       ],
#       "slowest_5": [
#         {"suite": str, "name": str, "status": str, "time_s": float}, ...
#       ]
#     }

import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def parse_junit(xml_path: str) -> dict:
    path = Path(xml_path)
    if not path.exists():
        raise SystemExit(f"junit_parse: file not found: {xml_path}")

    tree = ET.parse(path)
    root = tree.getroot()  # <testsuites>

    if root.tag != "testsuites":
        raise SystemExit(
            f"junit_parse: expected <testsuites> root, got <{root.tag}>"
        )

    total_tests = int(root.get("tests", 0))
    total_failures = int(root.get("failures", 0))

    suites = []
    failures = []
    skipped = []
    all_cases = []
    total_time = 0.0

    for suite in root.findall("testsuite"):
        suite_name = suite.get("name", "")
        suite_time = float(suite.get("time", 0))
        suite_skipped = int(suite.get("skipped", 0))
        total_time += suite_time

        suites.append({
            "name": suite_name,
            "tests": int(suite.get("tests", 0)),
            "failures": int(suite.get("failures", 0)),
            "skipped": suite_skipped,
            "time_s": suite_time,
        })

        for case in suite.findall("testcase"):
            case_time = float(case.get("time", 0))
            case_data = {
                "suite": suite_name,
                "name": case.get("name", ""),
                "status": case.get("status", ""),
                "time_s": case_time,
                "assertions": int(case.get("assertions", 0)),
            }
            all_cases.append(case_data)

            failure = case.find("failure")
            if failure is not None:
                failures.append({
                    "suite": suite_name,
                    "name": case.get("name", ""),
                    "time_s": case_time,
                    "assertions": int(case.get("assertions", 0)),
                    "message": failure.get("message", ""),
                    "details": (failure.text or "").strip(),
                })

            skip = case.find("skipped")
            if skip is not None:
                skipped.append({
                    "suite": suite_name,
                    "name": case.get("name", ""),
                    "message": skip.get("message", ""),
                    "details": (skip.text or "").strip(),
                })

    all_cases.sort(key=lambda c: c["time_s"], reverse=True)
    slowest = [
        {
            "suite": c["suite"],
            "name": c["name"],
            "status": c["status"],
            "time_s": c["time_s"],
        }
        for c in all_cases[:5]
    ]

    total_skipped = len(skipped)
    total_passed = total_tests - total_failures - total_skipped

    return {
        "overall_result": "PASS" if total_failures == 0 else "FAIL",
        "total_tests": total_tests,
        "total_passed": total_passed,
        "total_failed": total_failures,
        "total_skipped": total_skipped,
        "total_time_s": round(total_time, 4),
        "suites": suites,
        "failures": failures,
        "skipped": skipped,
        "slowest_5": slowest,
    }


def print_summary(data: dict) -> None:
    print()
    print("=== godot-pack-test summary ===")
    print(f"  result:   {data['overall_result']}")
    print(
        f"  tests:    {data['total_tests']} total, "
        f"{data['total_passed']} passed, "
        f"{data['total_failed']} failed, "
        f"{data['total_skipped']} skipped"
    )
    print(f"  duration: {data['total_time_s']}s")

    suites = data.get("suites", [])
    if len(suites) > 0:
        print()
        print(f"  Suites ({len(suites)}):")
        for s in suites:
            status = "OK" if s["failures"] == 0 else "FAIL"
            print(
                f"    [{status}] {s['name']} "
                f"- {s['tests']}t / {s['failures']}f / {s['skipped']}s "
                f"({s['time_s']}s)"
            )

    failures = data.get("failures", [])
    if failures:
        print()
        print(f"  Failures ({len(failures)}):")
        for f in failures:
            print(f"    - {f['suite']}::{f['name']} ({f['time_s']}s)")
            details = f.get("details") or f.get("message", "")
            for line in details.splitlines():
                print(f"        {line.strip()}")

    skipped = data.get("skipped", [])
    if skipped:
        print()
        print(f"  Skipped ({len(skipped)}):")
        for sk in skipped:
            details = sk.get("details") or sk.get("message", "")
            print(f"    - {sk['suite']}::{sk['name']} - {details}")

    slowest = data.get("slowest_5", [])
    if slowest:
        print()
        print("  Slowest 5:")
        for c in slowest:
            print(
                f"    [{c['status']:>7}] {c['time_s']:>8.4f}s  "
                f"{c['suite']}::{c['name']}"
            )
    print()


def main():
    argv = sys.argv[1:]
    mode = "json"
    if "--summary" in argv:
        mode = "summary"
        argv = [a for a in argv if a != "--summary"]

    if len(argv) < 1:
        print(
            "Usage: junit_parse.py [--summary] <path-to-results.xml>",
            file=sys.stderr,
        )
        sys.exit(2)

    data = parse_junit(argv[0])
    if mode == "summary":
        print_summary(data)
    else:
        print(json.dumps(data, indent=2))

    # Exit code reflects overall result for easy shell chaining
    sys.exit(0 if data["overall_result"] == "PASS" else 1)


if __name__ == "__main__":
    main()
