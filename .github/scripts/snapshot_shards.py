"""Balance whole AuraTests suites across independent snapshot simulators."""

import json
import math
import sys
from pathlib import Path


def planned_tests(plan: object) -> list[str]:
    if not isinstance(plan, dict) or not isinstance(plan.get("values"), list):
        raise ValueError("Invalid snapshot test plan")
    if plan.get("errors") != []:
        raise ValueError("Snapshot test enumeration failed")

    identifiers: list[str] = []
    for configuration in plan["values"]:
        if not isinstance(configuration, dict) or not isinstance(configuration.get("enabledTests"), list):
            raise ValueError("Invalid snapshot test configuration")
        if configuration.get("disabledTests") != []:
            raise ValueError("Snapshot test plan contains disabled tests")
        for test in configuration["enabledTests"]:
            if not isinstance(test, dict) or not isinstance(test.get("identifier"), str):
                raise ValueError("Invalid snapshot test identifier")
            identifier = test["identifier"]
            parts = identifier.split("/", maxsplit=2)
            if len(parts) != 3 or parts[0] != "AuraTests" or not all(parts):
                raise ValueError(f"Invalid AuraTests identifier: {identifier}")
            identifiers.append(identifier)

    if not identifiers or len(identifiers) != len(set(identifiers)):
        raise ValueError("Snapshot enumeration must contain unique tests")
    return sorted(identifiers)


def create_plan(
    plan: object,
    durations: dict[str, float],
    count: int,
) -> list[list[str]]:
    tests_by_suite: dict[str, list[str]] = {}
    for identifier in planned_tests(plan):
        suite = identifier.split("/", maxsplit=2)[1]
        tests_by_suite.setdefault(suite, []).append(identifier)

    if not 1 <= count <= len(tests_by_suite):
        raise ValueError("Snapshot shard count must fit the number of suites")

    def duration(suite: str) -> float:
        return durations.get(suite, 1.0)

    shards: list[list[str]] = [[] for _ in range(count)]
    loads = [0.0] * count
    for suite in sorted(tests_by_suite, key=lambda name: (-duration(name), name)):
        index = min(range(count), key=lambda shard: (loads[shard], shard))
        shards[index].extend(tests_by_suite[suite])
        loads[index] += duration(suite)
    return [sorted(shard) for shard in shards]


def verify_completed_tests(expected: list[str], inventory: object) -> list[str]:
    completed: list[str] = []
    remaining = [inventory]
    while remaining:
        node = remaining.pop()
        if isinstance(node, dict):
            node_type = node.get("nodeType")
            if node_type in ("Test Case", "Arguments") and node.get("result") != "Passed":
                raise ValueError(f"Snapshot test did not pass: {node.get('name', node.get('nodeIdentifier'))}")
            if node_type == "Test Case":
                identifier = node.get("nodeIdentifier")
                if not isinstance(identifier, str):
                    raise ValueError("Invalid snapshot result test identifier")
                completed.append(f"AuraTests/{identifier}")
            remaining.extend(node.values())
        elif isinstance(node, list):
            remaining.extend(node)

    if sorted(completed) != sorted(expected):
        raise ValueError(
            "The snapshot test results differ from the planned shard. "
            f"Missing: {sorted(set(expected) - set(completed))}. "
            f"Unexpected: {sorted(set(completed) - set(expected))}. "
            f"Expected {len(expected)} executions, found {len(completed)}."
        )
    return sorted(completed)


def required_identifiers(record: dict[str, object], key: str) -> list[str]:
    values = record.get(key)
    if not isinstance(values, list) or not values or not all(isinstance(value, str) for value in values):
        raise ValueError(f"Invalid snapshot inventory field: {key}")
    return sorted(values)


def verify_receipts(first: object, second: object) -> int:
    if not isinstance(first, dict) or not isinstance(second, dict):
        raise ValueError("Invalid snapshot shard receipt")

    enumerated = required_identifiers(first, "enumerated")
    if enumerated != required_identifiers(second, "enumerated"):
        raise ValueError("Snapshot shards enumerated different AuraTests inventories")
    if len(enumerated) != len(set(enumerated)):
        raise ValueError("The full snapshot inventory contains duplicate identifiers")

    completed = required_identifiers(first, "completed") + required_identifiers(second, "completed")
    if sorted(completed) != enumerated:
        raise ValueError("The snapshot shards must execute every enumerated test exactly once")
    return len(completed)


def read_json(path: str) -> object:
    return json.loads(Path(path).read_text(encoding="utf-8"))


def read_durations(path: str) -> dict[str, float]:
    recorded = read_json(path)
    if not isinstance(recorded, dict):
        raise ValueError("Invalid snapshot suite durations")

    durations: dict[str, float] = {}
    for suite, duration in recorded.items():
        if not isinstance(duration, (int, float)) or not math.isfinite(duration) or duration <= 0:
            raise ValueError(f"Invalid snapshot duration for {suite}")
        durations[suite] = float(duration)
    return durations


if __name__ == "__main__":
    match sys.argv[1:]:
        case ["plan", enumeration_path, durations_path, ("0" | "1") as shard, output_path]:
            enumeration = read_json(enumeration_path)
            tests = create_plan(enumeration, read_durations(durations_path), 2)[int(shard)]
            filters = sorted({"/".join(identifier.split("/", maxsplit=2)[:2]) for identifier in tests})
            record = {"enumerated": planned_tests(enumeration), "tests": tests, "filters": filters}
            Path(output_path).write_text(json.dumps(record) + "\n", encoding="utf-8")
        case ["verify", plan_path, results_path, receipt_path]:
            plan = read_json(plan_path)
            if not isinstance(plan, dict):
                raise ValueError("Invalid snapshot shard plan")
            completed = verify_completed_tests(required_identifiers(plan, "tests"), read_json(results_path))
            receipt = {"enumerated": required_identifiers(plan, "enumerated"), "completed": completed}
            Path(receipt_path).write_text(json.dumps(receipt) + "\n", encoding="utf-8")
            print(f"Verified {len(completed)} snapshot shard tests.")
        case ["combine", first_path, second_path]:
            count = verify_receipts(read_json(first_path), read_json(second_path))
            print(f"Verified all {count} AuraTests tests ran exactly once across both shards.")
        case _:
            raise SystemExit("Expected plan, verify, or combine with the corresponding paths")
