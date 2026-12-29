# DogSC macOS UI checks

Independent UI tests for [DogSC v0.4.3](https://github.com/laogou717/dogsc/releases/tag/v0.4.3) on a standard GitHub Actions Apple Silicon runner.

The harness uses an ephemeral Mac and a fresh profile. It verifies the upstream release digest and bundle identity before launch. The app source, Windows project and user files are outside this repository. Captures are scoped to DogSC windows. A failed permission check is recorded, never converted into a substitute screenshot.

Runs are triggered manually. The output contains only UI evidence and diagnostics from the test machine.
