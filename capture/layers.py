"""Extract original Core Animation layers for native layout adaptation."""
from pathlib import Path
import json
import sys
import tempfile
import zlib

from film import HERE, LIMIT, build, check, command, digest, prepare, save_json


def assemble(root: Path):
    code, evidence = prepare(root)
    # Allow the test fixture to move its destination. The original source
    # fragments remain byte-identical, including the goal calculation.
    needle = b"static let window = Viewport("
    check(code.count(needle) == 1, "Ambiguous test fixture")
    code = code.replace(needle, b"static var window = Viewport(")
    code = code[:code.index(b"@main\n@MainActor\nprivate enum SampleNativeFilm")]
    code += (HERE / "Layers.swift").read_bytes()
    for span in evidence["spans"].values():
        offset = span["destination"]
        end = offset + span["endExclusive"] - span["begin"]
        check(digest(code[offset:end]) == span["sha256"], "Original fragment changed")
    evidence["compilationUnitSHA256"] = digest(code)
    evidence["layerHarnessSHA256"] = digest((HERE / "Layers.swift").read_bytes())
    return code, evidence


def pack(work: Path, theme: str, out: Path, audit: dict):
    layers = json.loads((work / "layers.json").read_text(encoding="utf8"))
    check(set(layers) == {"assembly", "wordmark", "base", "eye", "shiftedEye"}, "Missing native layer")
    check(all(len(layer["frames"]) == 215 for layer in layers.values()), "Missing layer times")
    check(layers["assembly"]["frames"][-1]["box"] == [597, 360, 324, 323], "Landing footprint changed")
    eye = layers["eye"]["frames"][-1]["alphaMoments"]
    shifted = layers["shiftedEye"]["frames"][-1]["alphaMoments"]
    check(abs(eye[0] - 771) < 1 and abs(eye[1] - 499.66) < 1, "Unexpected final pupil")
    check(abs(shifted[0] - eye[0] - 500) < .1 and abs(shifted[1] - eye[1] - 235) < .1, "Probe displacement")
    payload = theme + ".layers"
    with (out / payload).open("xb") as archive:
        for name in ["assembly", "wordmark", "base"]:
            with (work / (name + ".bgra")).open("rb") as stream:
                for i, frame in enumerate(layers[name]["frames"]):
                    check(frame["pts"] == i and frame["timescale"] == 60, "Unexpected layer clock")
                    x, y, w, h = frame["box"]
                    check(0 <= x <= x + w <= 1920 and 0 <= y <= y + h <= 1080, "Bad crop")
                    pixels = stream.read(w * h * 4)
                    check(len(pixels) == w*h*4, "Missing layer pixels")
                    block = zlib.compress(pixels, 6) if pixels else b""
                    frame.update(offset=archive.tell(), length=len(block), sha256=digest(pixels))
                    archive.write(block)
                check(stream.read(1) == b"", "Unindexed pixels")
        size = archive.tell()
    check(size < LIMIT, "Layer capture too large")
    save_json(out / (theme + ".json"), dict(version=1, layers=layers, payload=payload, theme=theme,
        provenance=audit, bytes=size, format="BGRA8-premultiplied-sRGB", rowOrder="top-first"))
    print(f"Original layers: {size} bytes")


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--verify-source":
        _, evidence = assemble(Path(sys.argv[2]))
        print(json.dumps(evidence, indent=2))
        return
    check(len(sys.argv) == 4 and sys.argv[3] in ("light", "dark"), "Usage: layers.sh SOURCE OUTPUT THEME")
    root, out, theme = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3]
    check(root != out and root not in out.parents, "Output inside the original checkout")
    check(not out.exists() or out.is_dir() and not any(out.iterdir()), "Expected a new or empty destination")
    code, evidence = assemble(root)
    with tempfile.TemporaryDirectory(prefix="dogsc-original-layers-") as tmp:
        work = Path(tmp)
        unit = work / "OriginalLayers.swift"
        unit.write_bytes(code)
        check(unit.read_bytes() == code, "Temporary Swift unit mismatch")
        binary = work / "layers"
        build(unit, binary, "Metal")
        command([str(binary), str(work), theme], 240)
        check(assemble(root)[0] == code, "Input source changed")
        out.mkdir(parents=True, exist_ok=True)
        pack(work, theme, out, evidence)


if __name__ == "__main__":
    main()
