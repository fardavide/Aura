from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from snapshot_shards import create_plan, verify_completed_tests, verify_receipts


class TestSnapshotShards(unittest.TestCase):
    def test_given_unequal_suite_durations_when_planning_two_shards_then_whole_suites_balance_without_losing_test_identifiers(
        self: TestSnapshotShards,
    ) -> None:
        # given
        camera_tests = [
            "AuraTests/CameraDetailSnapshotTests/given live playback then controls fit()",
            "AuraTests/CameraDetailSnapshotTests/given a failure then retry fits()",
        ]
        recording_test = "AuraTests/RecordingPlayerSnapshotTests/given a playing recording then controls fit()"
        timeline_test = "AuraTests/TimelineScreenSnapshotTests/given multiple cameras then the grid fits()"
        settings_test = "AuraTests/SettingsSnapshotTests/given a server then connection details fit()"
        durations = {
            "CameraDetailSnapshotTests": 9.0,
            "RecordingPlayerSnapshotTests": 7.0,
            "SettingsSnapshotTests": 1.0,
            "TimelineScreenSnapshotTests": 3.0,
        }
        enumeration = {
            "errors": [],
            "values": [{
                "disabledTests": [],
                "enabledTests": [
                    {"identifier": identifier}
                    for identifier in [camera_tests[0], timeline_test, camera_tests[1], recording_test, settings_test]
                ],
                "testPlan": "Aura",
            }],
        }

        # when
        shards = create_plan(enumeration, durations, 2)

        # then
        self.assertCountEqual(
            [sorted(shard) for shard in shards],
            [sorted([*camera_tests, settings_test]), sorted([recording_test, timeline_test])],
        )

    def test_given_xcode_omits_a_planned_test_when_verifying_a_shard_then_verification_fails(
        self: TestSnapshotShards,
    ) -> None:
        # given
        expected = ["AuraTests/CameraDetailSnapshotTests/portrait()", "AuraTests/CameraDetailSnapshotTests/landscape()"]
        results = {"testNodes": [{
            "nodeType": "Test Case",
            "nodeIdentifier": "CameraDetailSnapshotTests/portrait()",
            "result": "Passed",
        }]}

        # when
        with self.assertRaises(ValueError) as error:
            verify_completed_tests(expected, results)

        # then
        self.assertIn("snapshot test results differ", str(error.exception))

    def test_given_shards_repeat_one_case_and_miss_another_when_verifying_both_then_verification_fails(
        self: TestSnapshotShards,
    ) -> None:
        # given
        portrait = "AuraTests/CameraDetailSnapshotTests/portrait()"
        landscape = "AuraTests/CameraDetailSnapshotTests/landscape()"
        first = {"enumerated": [portrait, landscape], "completed": [portrait]}
        second = {"enumerated": [portrait, landscape], "completed": [portrait]}

        # when
        with self.assertRaises(ValueError) as error:
            verify_receipts(first, second)

        # then
        self.assertIn("exactly once", str(error.exception))


if __name__ == "__main__":
    unittest.main()
