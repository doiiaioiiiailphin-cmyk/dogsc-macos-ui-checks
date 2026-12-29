"""Compile only unmodified DogSC animation declarations and layout statements.

No app source is edited. Every extracted span is copied as raw bytes and signed
into the resulting recording metadata with its original start and end offsets.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zlib


HERE = Path(__file__).resolve().parent
ROOT_SHA = "f57b46968b81fbf4bed287fe6e5ee68eb65639bc"
SOURCES = {
    "ink": ("DesignSystem/EditorDesignTokens.swift", "51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
    "art": ("DesignSystem/DogArtwork.swift", "11c83f5b7b58a0cdcfbc778d50f7adbef64500feff332afdba52ba718b596b4b"),
    "landing": ("DesignSystem/DogMark.swift", "be7434361bba37fda3b204ceff766eb5216655f95c0cabf36841a19df94361d3"),
    "intro": ("Onboarding/FirstLaunchIntroduction.swift", "d5fb6b5bb3cb04a08909f341465a548d7587dede19dc6c665f27c3c8cdf3e9eb"),
}
LIMIT = 150 * 1024 * 1024


def digest(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def check(value, message):
    if not value:
        raise ValueError(message)


def prepare(root: Path):
    head = subprocess.check_output(["git", "-C", str(root), "rev-parse", "HEAD"], text=True).strip()
    check(head == ROOT_SHA, "Unexpected upstream revision")
    original = {}
    evidence = {"version": "0.4.3", "commit": head, "files": {}, "spans": {}}
    for key, (name, pin) in SOURCES.items():
        filename = "Sources/DogSCApp/" + name
        data = (root / filename).read_bytes()
        check(digest(data) == pin, filename + " does not match the official release")
        check(data == subprocess.check_output(["git", "-C", str(root), "show", "HEAD:" + filename]), filename)
        original[key] = data
        evidence["files"][key] = {"path": filename, "sha256": pin, "bytes": len(data)}

    code = bytearray()
    def span(key, label, first=b"", until=None):
        data = original[key]
        start = data.index(first)
        end = data.index(until, start) if until else len(data)
        piece = data[start:end]
        check(piece, "Empty source span")
        offset = len(code)
        code.extend(piece)
        evidence["spans"][label] = {"source": key, "begin": start, "endExclusive": end, "destination": offset,
                                   "firstLine": 1 + data[:start].count(b"\n"),
                                   "lastLine": 1 + data[:end].rstrip(b"\n").count(b"\n"),
                                   "sha256": digest(piece)}
        code.extend(b"\n")

    code.extend(b"import AppKit\nimport QuartzCore\nimport SwiftUI\n")
    span("ink", "SkyInk", until=b"public enum EditorTheme {")
    span("art", "DogArtworkAndLights")
    span("landing", "DogLanding", b"enum DogLanding {", b"// Only reacts while a hand is nearby")
    span("intro", "SequenceArtAndCGRect", b"private struct SequenceArt {")
    # The fixture is measured from the signed app on the reference VM. No
    # animation positions, keyframes, timing functions or artwork are generated.
    code.extend(b"""
private enum FilmFixture {
    struct Viewport {
        let frame: CGRect
        let backingScaleFactor: CGFloat
    }
    static let screen = Viewport(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), backingScaleFactor: 1)
    static let window = Viewport(frame: CGRect(x: 523, y: 1080 - 256 - 521, width: 874, height: 521), backingScaleFactor: 1)
""")
    span("intro", "FirstLight.length", b"    private static let length = ", b"\n")
    code.extend(b"""
    @MainActor static func originalTree(theme: DogLight) -> (CALayer, CALayer, Double, CGPoint, CGFloat) {
        let pace = 1.0
""")
    span("intro", "FirstLight.geometry", b"        let frame = screen.frame", b"        let stage = StageWindow")
    span("intro", "FirstLight.root", b"        let root = CALayer()", b"        host.layer = root")
    span("intro", "FirstLight.arrange", b"        let tree = CALayer()", b"        stage.makeKeyAndOrderFront")
    span("intro", "FirstLight.commit", b"        root.addSublayer(tree)", b"        let density = screen.backingScaleFactor")
    code.extend(b"        return (root, tree, length, goal, DogLanding.side * ratio)\n    }\n}\n")
    host = (HERE / "Film.swift").read_bytes()
    code.extend(host)
    evidence.update({"harnessSHA256": digest(host), "compilationUnitSHA256": digest(code),
                     "geometryFromRun": "52560743199"})
    for key in evidence["spans"].values():
        offset = key["destination"]
        span_bytes = original[key["source"]][key["begin"]:key["endExclusive"]]
        check(code[offset:offset + len(span_bytes)] == span_bytes, "Assembly changed a source byte")
    return bytes(code), evidence


def command(args: list[str], timeout: int):
    status = subprocess.run(args, timeout=timeout)
    check(status.returncode == 0, f"{Path(args[0]).name} exited {status.returncode}")


def build(unit: Path, output: Path, backend: str):
    args = ["xcrun", "swiftc", "-O", "-swift-version", "5", "-parse-as-library",
            "-target", "arm64-apple-macosx14.2"]
    if backend == "CGL":
        args += ["-DFILM_OPENGL", "-import-objc-header", str(HERE / "FilmGL.h"), "-framework", "OpenGL"]
    args += [str(unit), "-o", str(output)]
    command(args, 120)


def alpha_box(frame: bytes, width: int, height: int):
    alpha = frame[3::4]
    x0, y0, x1, y1 = width, height, 0, 0
    for y in range(height):
        row = alpha[y * width:(y + 1) * width]
        right = len(row.rstrip(b"\0"))
        if right:
            x0, y0 = min(x0, width - len(row.lstrip(b"\0"))), min(y0, y)
            x1, y1 = max(x1, right), y + 1
    return [x0, y0, x1 - x0, y1 - y0] if x1 else None


def probe(folder: Path, metadata: dict) -> tuple[dict, dict]:
    data = json.loads((folder / "index.json").read_text(encoding="utf8"))
    width, height = data["screen"][2:]
    count, fps = data["frameCount"], data["targetFPS"]
    stride = width * height * 4
    check((width, height, count, fps) == (1920, 1080, 215, 60), "Unexpected film geometry or rate")
    check(data["welcome"] == [523, 256, 874, 521], "Destination differs from approved capture")
    raw = folder / "pixels.bgra"
    check(raw.stat().st_size == stride * count, "Unexpected byte count")
    corners = []
    with raw.open("rb") as pixels:
        for index in [0, 3, 17, 90, 166, 214]:
            pixels.seek(index * stride)
            frame = pixels.read(stride)
            alphas = [frame[p] for p in [3, width * 4 - 1, stride - 1, stride - width * 4 + 3]]
            corners.append({"index": index, "alpha": alphas})
        landing = alpha_box(frame, width, height)
    metadata["cornerChecks"] = corners
    metadata["rawLandingBox"] = landing
    print(json.dumps(metadata, ensure_ascii=True), flush=True)
    check(max(corners[0]["alpha"]) <= 3, "The first native frame has no transparent start")
    check(min(corners[3]["alpha"]) >= 250, "The middle of the native stage is not opaque")
    check(max(corners[-1]["alpha"]) == 0 and landing, "The native foreground did not land over clear pixels")
    x, y, w, h = landing
    check(260 <= w <= 460 and 260 <= h <= 460 and abs(x + w/2 - data["goal"][0]) <= 35,
          "Unexpected landing footprint")
    # The reference physical image is top first. CGL readback may instead
    # enumerate the bottom scan line first. Reorder complete scan lines only.
    known_top = 360
    top_first = abs(y - known_top) <= abs(height - y - h - known_top)
    metadata["rawRowOrder"] = "top-first" if top_first else "bottom-first"
    metadata["landingBox"] = [x, y if top_first else height - y - h, w, h]
    check(abs(metadata["landingBox"][1] - known_top) <= 22, "Unexpected vertical origin")
    return data, metadata


def encode(folder: Path, data: dict, details: dict, theme: str, level: int) -> int:
    width, height = data["screen"][2:]
    row = width * 4
    stride = row * height
    previous = None
    seen = set()
    with (folder / "pixels.bgra").open("rb") as src, (folder / (theme + ".frames")).open("wb") as dst:
        for i, frame in enumerate(data["frames"]):
            check(frame["index"] == frame["pts"] == i and frame["timescale"] == 60, "Source timing changed")
            block = src.read(stride)
            if details["rawRowOrder"] == "bottom-first":
                block = b"".join(block[k:k + row] for k in range(stride - row, -1, -row))
            key = previous is None or i % 120 == 0
            as_int = int.from_bytes(block, "little")
            delta = block if key else (as_int ^ previous).to_bytes(stride, "little")
            previous = as_int
            compressor = zlib.compressobj(level, zlib.DEFLATED, -15)
            packed = compressor.compress(delta) + compressor.flush()
            sha = digest(block)
            seen.add(sha)
            frame.update(encoding="deflate" if key else "xor-deflate", length=len(packed), offset=dst.tell(), sha256=sha)
            dst.write(packed)
        total = dst.tell()
    details["uniquePixelHashes"] = len(seen)
    check(len(seen) >= 160, "Native frames are static or the layer clock was ignored")
    return total


def save_json(path: Path, data: dict):
    with path.open("x", encoding="utf8") as stream:
        json.dump(data, stream, sort_keys=True, separators=(",", ":"))


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--verify-source":
        code, evidence = prepare(Path(sys.argv[2]))
        print(json.dumps(evidence, indent=2))
        return
    if len(sys.argv) != 4 or sys.argv[3] not in ("light", "dark"):
        raise SystemExit("Usage: bash film.sh DOGSC_CHECKOUT EMPTY_OUTPUT_DIR light|dark")
    root, out, theme = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3]
    check(root != out and root not in out.parents, "Output must be outside the original checkout")
    check(not out.exists() or out.is_dir() and not any(out.iterdir()), "Expected a new or empty destination")
    code, evidence = prepare(root)
    out.mkdir(parents=True, exist_ok=True)
    save_json(out / "source.json", evidence)
    diagnostics = []
    with tempfile.TemporaryDirectory(prefix="dogsc-original-film-") as top:
        top = Path(top)
        unit = top / "OriginalFilm.swift"
        unit.write_bytes(code)
        check(unit.read_bytes() == code, "Temporary Swift source mismatch")
        for backend in ("Metal", "CGL"):
            folder = top / backend
            folder.mkdir()
            details = {"backend": backend}
            diagnostics.append(details)
            try:
                binary = folder / "film"
                build(unit, binary, backend)
                command([str(binary), str(folder), theme], 165)
                data, details = probe(folder, details)
                total = encode(folder, data, details, theme, 5)
                if total > LIMIT - 2**20:
                    total = encode(folder, data, details, theme, 9)
                check(total <= LIMIT - 2**20, f"Capture exceeds archive budget: {total}")
                data.update(status="available", payload=theme + ".frames", bytes=total,
                            provenance=evidence, diagnostics=diagnostics, rowOrder="top-first")
                source, check_evidence = prepare(root)
                check(source == code and check_evidence == evidence, "Sources changed during processing")
                with (folder / data["payload"]).open("rb") as src, (out / data["payload"]).open("xb") as dst:
                    shutil.copyfileobj(src, dst, 2**20)
                save_json(out / (theme + ".json"), data)
                print(f"{data['renderer']} produced {data['frameCount']} frames, {total} bytes", flush=True)
                return
            except (ValueError, subprocess.SubprocessError, OSError, KeyError) as exc:
                details["error"] = str(exc)
                print(f"{backend} failed: {exc}", file=sys.stderr, flush=True)
    save_json(out / "failed.json", {"status": "failed", "attempts": diagnostics})
    raise SystemExit("Could not collect a validated CARenderer sequence")


if __name__ == "__main__":
    main()

