"""Measure original EditorPopover CABasicAnimation rendering at 480 Hz.
python3 capture/popover.py CLEAN_DOGSC_ROOT EMPTY_OUTPUT_FOLDER
Uses only the stand-alone QA texture and a pinned source span.
"""
import hashlib, json, math, platform, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SHA = "50b39c862aad7264eaa90bd9053217a88e59517fd443ba292ad89fb8e4374e83"
SOURCE = "Sources/DogSCApp/DesignSystem/EditorPopover.swift"
HZ = 480

def extract(root):
    swift = (root / SOURCE).read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(swift).hexdigest() != SHA:
        raise ValueError("Unexpected EditorPopover.swift")
    setup = "\n".join(swift.decode().splitlines()[265:275]) + "\n"
    film = (HERE / "Film.swift").read_text("utf8").split("\n@main\n", 1)[0]
    program = (HERE / "Popover.swift").read_text("utf8")
    assert program.count("/* DECLARATIONS */") == 1
    return film + program.replace("/* DECLARATIONS */", setup), hashlib.sha256(setup.encode()).hexdigest()

def run(root, out):
    src, span = extract(root)
    if platform.system() != "Darwin":
        raise ValueError("This native measurement requires macOS")
    if out == root or root in out.parents or (out.exists() and any(out.iterdir())):
        raise ValueError("Expected an empty folder outside the checkout")
    out.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="dogsc-popover-") as temp:
        unit = Path(temp) / "Probe.swift"
        unit.write_text(src,encoding="utf8")
        for backend in ("Metal","CGL"):
            target = unit.with_name(backend)
            args = ["xcrun", "swiftc", "-O", "-swift-version", "5", "-parse-as-library",
                    "-target", platform.machine()+"-apple-macosx14.2"]
            if backend == "CGL":
                args += ["-DFILM_OPENGL", "-import-objc-header", str(HERE/"FilmGL.h"), "-framework", "OpenGL"]
            data_file = unit.with_name(backend+".json")
            try:
                subprocess.run(args+[str(unit),"-o",str(target)],check=True,timeout=120)
                subprocess.run([str(target),str(data_file)],check=True,timeout=40)
                raw = json.loads(data_file.read_text())
                shifts, alphas = raw["centroids"],raw["alphas"]
                # The reveal marker measures the unmodified 5 pt translation
                # magnified by its parent. CGL and Metal can invert readback Y.
                delta = shifts[-1]-shifts[0]
                if abs(abs(delta)-5*512)>1 or abs(alphas[0])>1e-6 or alphas[-1]!=1.:
                    raise ValueError(("Missing native endpoint", delta, alphas[0], alphas[-1]))
                values = dict(popoverReveal=[(v-shifts[0])/delta for v in shifts],popoverFade=alphas)
                for key, duration in (("popoverReveal",raw["reveal"]),("popoverFade",raw["fade"])):
                    series = values[key]
                    if (len(series)!=math.ceil(HZ*duration)+1 or len(set(series))<20 or
                        any(not math.isfinite(v) or v < 0 or v > 1 for v in series) or
                        any(a-b>0.0005 for a,b in zip(series,series[1:]))):
                        raise ValueError(("Rejected renderer samples", key, series))
                report = dict(source=SOURCE,sha256=SHA,lines=[266,275],spanSHA256=span,backend=backend,
                              raw=raw,clock="number / 480, until first frame at or after each duration")
                for name,obj in (("receipt",report),("popover",dict(hz=HZ,values=values))):
                    with (out/(name+".json")).open("x",encoding="utf8") as stream:
                        json.dump(obj,stream,allow_nan=False)
                print(backend, {k:len(seq) for k,seq in values.items()})
                return
            except (ValueError,KeyError,subprocess.SubprocessError) as exc:
                print(backend,"failed",exc, file=sys.stderr)
    raise RuntimeError("No validated native samples")

if __name__=="__main__":
    if len(sys.argv)!=3:
        raise SystemExit("Usage: python3 capture/popover.py CLEAN_DOGSC_ROOT EMPTY_OUTPUT_FOLDER")
    run(Path(sys.argv[1]).resolve(),Path(sys.argv[2]).resolve())

