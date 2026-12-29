"""Render v0.4.3 tour timings, highlights and export tip offscreen.
python3 capture/tour.py CLEAN_DOGSC_ROOT EMPTY_OUTPUT_FOLDER
"""
import hashlib
import json
import math
import platform
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile

HERE=Path(__file__).resolve().parent
PINS={
    "tour":("Onboarding/FirstUseTour.swift","7c53434638b7a26eb06b710da3e0f7e127425bd1bc19e109f47c8037b768ce00"),
    "outline":("Onboarding/FirstUseTourHighlight.swift","61d2e386211832209905cb322aab9104b1541ed102784f976b2973fac05a2207"),
    "tip":("Export/EditorExportPreferencesButton.swift","cb52469511279bcfbf22ece5543ad1f775229ce82b271692af145ad6751fbba9"),
    "palette":("DesignSystem/EditorDesignTokens.swift","51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
}

def digest(b): return hashlib.sha256(b).hexdigest()

def extract(root):
    code={}
    for k,(name,sha) in PINS.items():
        data=(root/"Sources/DogSCApp"/name).read_bytes().replace(b"\r\n",b"\n")
        if digest(data)!=sha: raise ValueError(name)
        code[k]=data.decode("utf8").splitlines()
    spans={}
    def span(label,src,a,b):
        part="\n".join(code[src][a-1:b])+"\n"
        spans[label]=dict(file=PINS[src][0],firstLine=a,lastLine=b,sha256=digest(part.encode()))
        return part
    host=(HERE/"Film.swift").read_text("utf8").split("\n@main\n",1)[0]
    glyphs=(HERE/"Glyphs.swift").read_text("utf8")
    begin=glyphs.index("struct Command: Encodable")
    command=glyphs[begin:glyphs.index("\n}",begin)+2]+"\n"
    test=(HERE/"Tour.swift").read_text("utf8")
    for label,name,a,b in (("ENTRANCE","tour",526,527),("STEP","tour",500,501),
                           ("GLIDE","tour",773,775),("TIP","tip",289,298)):
        token="/* "+label+" */"
        assert test.count(token)==1
        test=test.replace(token,span(label,name,a,b))
    src=host+span("ink","palette",1,93)+span("outline","outline",1,15)+command+test
    assert src.count("{")==src.count("}")
    return src,dict(revision="f57b46968b81fbf4bed287fe6e5ee68eb65639bc",
                    sha256=digest(src.encode()),files=dict(PINS.values()),spans=spans)

def verify(work):
    raw=json.loads((work/"times.json").read_bytes())
    paths=json.loads((work/"paths.json").read_bytes())
    if len(paths)!=8 or any(len(s)<6 for s in paths.values()):
        raise ValueError("Missing highlight paths")
    x=raw["glide"]
    if abs(x[0]-160)>1 or abs(x[-1]-3744)>1:
        raise ValueError(("Missing glide endpoints",x[0],x[-1]))
    values=dict(tourGlide=[(v-x[0])/(x[-1]-x[0]) for v in x],tourEntrance=raw["enter"],tourStep=raw["step"])
    hz=480
    for name,duration in (("tourGlide",0.36),("tourEntrance",0.3),("tourStep",0.145)):
        seq=values[name]
        if (len(seq)!=math.ceil(duration*hz)+1 or len(set(seq))<18 or
            seq[0]!=0 or seq[-1]!=1 or any(not math.isfinite(v) for v in seq) or
            any(a-b>0.0006 for a,b in zip(seq,seq[1:]))):
            raise ValueError(("Rejected measurements",name,seq))
    pngs={}
    for label in ("dark","light"):
        for k in (1,2):
            for h in (59,76,93,110,127):
                key=f"tip.{label}.{h}.{k}x.png"
                b=(work/key).read_bytes()
                if not b.startswith(b"\x89PNG") or struct.unpack(">II",b[16:24])!=(339*k,(76+h)*k):
                    raise ValueError(key)
                pngs[key]=b
    return dict(hz=hz,values=values),pngs,dict(paths=paths,raw=raw)

def run(root,out):
    src,meta=extract(root)
    if platform.system()!="Darwin":
        raise ValueError("Native measurements require macOS 14.2")
    if out==root or root in out.parents or (out.exists() and any(out.iterdir())):
        raise ValueError("Choose an empty folder outside the checkout")
    out.mkdir(parents=True,exist_ok=True)
    for backend in ("Metal","CGL"):
        with tempfile.TemporaryDirectory(prefix="dogsc-tour-") as temp:
            work=Path(temp)
            unit=work/"Tour.swift"
            unit.write_bytes(src.encode())
            args=["xcrun","swiftc","-O","-swift-version","5","-parse-as-library",
                  "-target",platform.machine()+"-apple-macosx14.2"]
            if backend=="CGL":
                args+=["-DFILM_OPENGL","-import-objc-header",str(HERE/"FilmGL.h"),"-framework","OpenGL"]
            try:
                binary=work/"probe"
                subprocess.run(args+[str(unit),"-o",str(binary)],check=True,timeout=120)
                subprocess.run([str(binary),str(work)],check=True,timeout=90)
                timing,images,raw=verify(work)
            except (ValueError,KeyError,subprocess.SubprocessError,OSError) as exc:
                print(backend,"failed",exc,file=sys.stderr)
                continue
            meta.update(raw,backend=backend,images={k:digest(v) for k,v in images.items()})
            with zipfile.ZipFile(out/"ui_tour.zip","x",zipfile.ZIP_DEFLATED,compresslevel=9) as z:
                for k,data in images.items(): z.writestr(k,data)
                z.writestr("tour.json",json.dumps(timing,allow_nan=False))
                z.writestr("manifest.json",json.dumps(meta,allow_nan=False))
            meta["archiveSHA256"]=digest((out/"ui_tour.zip").read_bytes())
            (out/"tour.json").write_text(json.dumps(timing,allow_nan=False),encoding="utf8")
            (out/"receipt.json").write_text(json.dumps(meta,indent=2,allow_nan=False),encoding="utf8")
            print(backend,{k:len(v) for k,v in timing["values"].items()},len(images),"tip plates")
            return
    raise RuntimeError("No validated measurements")

if __name__=="__main__":
    if len(sys.argv)!=3:raise SystemExit("Usage: python3 capture/tour.py CLEAN_DOGSC_ROOT EMPTY_OUTPUT_FOLDER")
    run(Path(sys.argv[1]).resolve(),Path(sys.argv[2]).resolve())

