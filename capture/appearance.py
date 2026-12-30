"""Prepare the external SettingsViews XCTest against the pinned local v0.4.3 source."""
from hashlib import sha256
from pathlib import Path
import sys

ORIGINALS = {
    "App/AppSettingsView.swift": "d316bf755299701da835462413431b018e537534b0e6f48503d52ca4bfcfdff7",
    "DesignSystem/EditorControls.swift": "211e610b0a5f35c20dba96eaed7578edb5cf1c89471134aef8efd12f76044535",
}


def main(official, destination):
    checkout = Path(official).resolve(strict=True)
    target = Path(destination).resolve(strict=True)
    if (checkout in target.parents or target.parts[-3:] != ("Tests", "DogSCAppTests", "SettingsViews.swift")
            or target == Path(__file__).resolve().parents[1] / "tests/SettingsViews.swift"):
        raise ValueError("Use only the disposable package's copied XCTest")
    data = {}
    for name, expected in ORIGINALS.items():
        payload = (checkout / "Sources/DogSCApp" / name).read_bytes()
        if sha256(payload).hexdigest() != expected:
            raise ValueError("Unexpected stock source: " + name)
        data[name] = payload.splitlines(keepends=True)

    app = data["App/AppSettingsView.swift"]
    controls = data["DesignSystem/EditorControls.swift"]
    pieces = {
        b"// @APPEARANCE_CHOICES@": b"".join(app[519:588]),
        b"// @SELECTION_STROKE@": b"".join(app[555:558]),
        b"// @HOVER_CONDITION@": controls[1102],
        b"// @TOOLBAR_OVERLAY@": b"".join(controls[1107:1110]),
    }
    harness = target.read_bytes()
    for key, source in pieces.items():
        if harness.count(key) != 1:
            raise ValueError("Missing or repeated insertion point")
        harness = harness.replace(key, source)
    target.write_bytes(harness)


if __name__ == "__main__":
    main(*sys.argv[1:])
