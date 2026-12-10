from __future__ import annotations

import plistlib
import re
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path


class TestMinimumIosAppSmokeStep(unittest.TestCase):
    def test_given_the_provisioned_device_is_shut_down_when_running_the_smoke_step_then_it_launches_the_app(
        self: TestMinimumIosAppSmokeStep,
    ) -> None:
        # given
        scenario = self.Scenario()
        self.addCleanup(scenario.temporary_directory.cleanup)

        # when
        result = subprocess.run(
            scenario.sut,
            capture_output=True,
            cwd=scenario.working_directory,
            env=scenario.environment,
            text=True,
            timeout=10,
        )

        # then
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(scenario.launched_app.is_file(), "The smoke step never launched Aura")

    class Scenario:
        def __init__(self: TestMinimumIosAppSmokeStep.Scenario) -> None:
            repository = Path(__file__).resolve().parents[3]
            self.temporary_directory = tempfile.TemporaryDirectory()
            self.working_directory = Path(self.temporary_directory.name)
            self.launched_app = self.working_directory / "launched-app"
            app = self.working_directory / "MinimumIosApp/Build/Products/Debug-iphonesimulator/Aura.app"
            app.mkdir(parents=True)
            (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "fardavide.Aura"}))

            fake_commands = self.working_directory / "fake-commands"
            fake_commands.mkdir()
            xcrun = fake_commands / "xcrun"
            xcrun.write_text(
                '#!/bin/sh\n'
                'case "$*" in\n'
                '  "simctl boot MINIMUM-IOS-DEVICE"|"simctl bootstatus MINIMUM-IOS-DEVICE -b"*)\n'
                '    touch "$BOOTED_DEVICE" ;;\n'
                '  "simctl bootstatus MINIMUM-IOS-DEVICE")\n'
                '    [ -f "$BOOTED_DEVICE" ] || exit 1 ;;\n'
                '  "simctl install MINIMUM-IOS-DEVICE "*)\n'
                '    if [ ! -f "$BOOTED_DEVICE" ]; then\n'
                '      printf "%s\\n" "Error (com.apple.CoreSimulator.SimError, code=405): '
                'Unable to lookup in current state: Shutdown" >&2\n'
                '      exit 149\n'
                '    fi\n'
                '    [ -f "$4/Info.plist" ] || exit 96\n'
                '    touch "$INSTALLED_APP" ;;\n'
                '  "simctl launch MINIMUM-IOS-DEVICE fardavide.Aura")\n'
                '    [ -f "$BOOTED_DEVICE" ] && [ -f "$INSTALLED_APP" ] || exit 95\n'
                '    touch "$LAUNCHED_APP" ;;\n'
                '  *) printf "Unexpected xcrun command: %s\\n" "$*" >&2; exit 97 ;;\n'
                'esac\n'
            )
            xcrun.chmod(0o755)
            self.environment: dict[str, str] = {
                "BOOTED_DEVICE": str(self.working_directory / "booted-device"),
                "INSTALLED_APP": str(self.working_directory / "installed-app"),
                "LAUNCHED_APP": str(self.launched_app),
                "PATH": f"{fake_commands}:/usr/bin:/bin",
            }

            workflow = (repository / ".github/workflows/ci.yml").read_text()
            steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
            smoke_step = next(
                step for step in steps
                if step.startswith("Install and launch the Xcode 27-built app on iOS 26\n")
            )
            run = smoke_step.split("        run: ", maxsplit=1)[1]
            shell = textwrap.dedent(run.removeprefix("|\n")).replace(
                "${{ steps.simulator.outputs.simulator_id }}", "MINIMUM-IOS-DEVICE"
            )
            self.sut: list[str] = ["/bin/bash", "-e", "-c", shell]


if __name__ == "__main__":
    unittest.main()
