from __future__ import annotations

import re
import unittest
from pathlib import Path


class TestSnapshotWorkflow(unittest.TestCase):
    def test_when_building_snapshot_tests_then_compilation_does_not_depend_on_a_booted_device(
        self: TestSnapshotWorkflow,
    ) -> None:
        # given
        repository = Path(__file__).resolve().parents[3]
        workflow = (repository / ".github/workflows/ci.yml").read_text()

        # when
        steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
        build = next(
            index for index, step in enumerate(steps) if step.startswith("Build snapshot tests\n")
        )
        prepare = next(
            index for index, step in enumerate(steps) if step.startswith("Prepare iOS 27 snapshot simulator\n")
        )
        run = next(
            index for index, step in enumerate(steps) if step.startswith("Run and verify snapshot shard\n")
        )

        # then
        self.assertIn("-destination 'generic/platform=iOS Simulator'", steps[build])
        self.assertLess(build, prepare)
        self.assertLess(prepare, run)


if __name__ == "__main__":
    unittest.main()
