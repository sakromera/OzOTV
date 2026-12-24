# Working on OzOTV

## Ask before running automated UI tests

Before running `Tests/run_ui.sh` or driving a simulator, ask the user to choose between:

1. **Automated:** you run the UI tests.
2. **Manual:** you install the build and give the user a short test plan for a physical Apple TV or iPhone.

In the question, estimate both efforts and recommend the faster one. Count writing new tests or fixtures, build time and
likely reruns for the automated option, and the number of steps, installs and devices for the manual one. For reference,
the existing suites take about 2 minutes of test time on iOS and 1.5 minutes on tvOS, plus the build.

Ask once per change, not before every rerun. Manual usually suits visual checks, Siri Remote focus and real provider
playback. Automated usually suits regressions, and states that are hard to reach by hand, such as multi-device sync.

A manual test plan lists the device, numbered steps, and what the user should see at each step.

`bash Tests/run.sh` and compile checks are not UI tests. Run them without asking.

## Devices

See "OzOTV devices" in `.github/skills/release-app-version/SKILL.md` for which devices to install on.
