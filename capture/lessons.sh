#!/usr/bin/env bash
# bash capture/lessons.sh DOGSC_CHECKOUT EMPTY_OUTPUT
# bash capture/lessons.sh --verify-source DOGSC_CHECKOUT
set -euo pipefail
[[ $# == 2 ]] || { echo "Usage: bash lessons.sh DOGSC_CHECKOUT EMPTY_OUTPUT" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd -P)"
py=python3
if ! "$py" -B -c 'import sys;assert sys.version_info>=(3,8)' >/dev/null 2>&1; then py=python; fi
probe() {
"$py" -B - "$@" <<'PY'
import hashlib, json, re, struct, sys, zipfile
from pathlib import Path
pins = {
 "palette": ("DesignSystem/EditorDesignTokens.swift","51f3245c854396c692784d8576759f7417b82451866a29a2c1697503c26b2d73"),
 "dog": ("DesignSystem/DogArtwork.swift","11c83f5b7b58a0cdcfbc778d50f7adbef64500feff332afdba52ba718b596b4b"),
 "tour": ("Onboarding/FirstUseTour.swift","7c53434638b7a26eb06b710da3e0f7e127425bd1bc19e109f47c8037b768ce00"),
 "lesson": ("Onboarding/EditorLesson.swift","81069f79e19fb35bf51a8d3070b65989712ab44804e44a4bc74c879d6e273144"),
}
def digest(b): return hashlib.sha256(b).hexdigest()
def check(flag,message):
    if not flag: raise SystemExit(message)
def build(root,here):
    spans,files={},{}
    for key,(name,pin) in pins.items():
        data=(root/"Sources/DogSCApp"/name).read_bytes().replace(b"\r\n",b"\n")
        check(digest(data)==pin,"Changed input: "+name)
        files[key]=data.decode("utf8")
    def span(name,key,a,b):
        s="\n".join(files[key].splitlines()[a-1:b])+"\n"
        spans[name]=dict(source=pins[key][0],firstLine=a,lastLine=b,sha256=digest(s.encode()))
        return s
    body=span("label","lesson",16,19)
    lesson=files["lesson"]
    expr,duration,end=re.search(r"withAnimation\((\.linear\(duration: ([\d.]+)\))\) \{ t = ([\d.]+) \}",lesson).groups()
    delay=re.search(r"Task.sleep\(for: \.seconds\(([\d.]+)\)\)",lesson)[1]
    reduced=re.search(r"reduceMotion \? ([\d.]+) : t",lesson)[1]
    card=int(re.search(r"cardWidth = min\(kind == \.editor \? (\d+)",files["tour"])[1])
    pad=int(re.search(r"horizontal, (\d+)",span("inset","tour",856,856))[1])
    height=int(re.search(r"height: (\d+)",span("lessonHeight","tour",827,828))[1])
    width=card-2*pad
    check((width,height)==(284,68),"Unexpected lesson metrics")
    driver=(here/"Lessons.swift").read_text("utf8")
    unit=span("inks","palette",1,93)+span("pigments","dog",151,168)
    unit+="\nfunc appLocalized(_ key:String)->String { key }\n"+span("lesson","lesson",1,207)
    unit+=f"""
private let lessonRate = 60
private let lessonWidth: CGFloat = {width}, lessonHeight: CGFloat = {height}
private let lessonDuration: Double = {duration}, lessonDelay: Double = {delay}
private let lessonDestination: Double = {end}
private func originalAnimation() -> Animation {{ {expr} }}
@MainActor private func lessonView(step: EditorLesson.Example, t: Double, reduceMotion: Bool) -> some View {{
{body}
}}
"""+driver
    check(lesson.rstrip() in unit and body in unit and expr in unit,"Original body or clock unavailable")
    check(unit.count("{")==unit.count("}"),"Unbalanced harness")
    check("Image(systemName:" not in unit and "CTFont" not in unit,"Unexpected system asset")
    meta=dict(revision="f57b46968b81fbf4bed287fe6e5ee68eb65639bc",spans=spans,
              files=dict(pins.values()),sourceSHA256=digest(unit.encode()),
              probeSHA256=digest(driver.encode()),delay=float(delay),duration=float(duration),
              hz=60,reduced=float(reduced),size=[width,height],
              method="Unmodified LessonArt SwiftUI Canvas using upstream animation via AnimationContext and native 1x/2x ImageRenderer")
    return unit,meta

action,root,here=sys.argv[1:4]
unit,meta=build(Path(root),Path(here))
if action=="check":
    print(json.dumps(meta,sort_keys=True))
elif action=="build":
    out,work=map(lambda s: Path(s).resolve(),sys.argv[4:])
    root=Path(root).resolve()
    check(out!=root and root not in out.parents and (not out.exists() or not any(out.iterdir())),"Use an empty output directory outside the checkout")
    out.mkdir(parents=True,exist_ok=True)
    (work/"Lessons.swift").write_bytes(unit.encode())
elif action=="pack":
    out,work=map(Path,sys.argv[4:])
    values=json.loads((work/"clock.json").read_bytes())
    check(len(values)==round(meta["duration"]*meta["hz"])+1 and all(0<=v<=1.000001 for v in values),"Incomplete clock")
    meta.update(values=values,images={})
    seen=set()
    with zipfile.ZipFile(out/"ui_lessons.zip","x",zipfile.ZIP_DEFLATED,compresslevel=9) as archive:
        for step in ("library","monitor","inspector","timeline","trim","deliver"):
            for scale in (1,2):
                for theme in ("light","dark"):
                    name=f"{step}.{theme}.{scale}x"
                    hashes=[]
                    for i in [*range(len(values)),"reduced"]:
                        b=(work/name/f"{i}.png").read_bytes()
                        check(b.startswith(b"\x89PNG") and struct.unpack(">II",b[16:24])==(284*scale,68*scale),f"Broken {name}/{i}")
                        key=digest(b)
                        hashes.append(key)
                        if key not in seen:
                            archive.writestr(key+".png",b)
                            seen.add(key)
                    check(len(set(hashes))>=10,"Static lesson: "+name)
                    meta["images"][name]=hashes
        archive.writestr("manifest.json",json.dumps(meta,sort_keys=True,separators=(",",":")))
    with zipfile.ZipFile(out/"ui_lessons.zip") as archive:
        check(archive.testzip() is None,"Archive integrity failure")
    meta.pop("images")
    meta.update(sha256=digest((out/"ui_lessons.zip").read_bytes()),distinct=len(seen),frames=(len(values)+1)*24)
    (out/"lessons.json").write_text(json.dumps(meta,indent=2,sort_keys=True)+"\n",encoding="utf8")
    print("Verified",meta["frames"],"frames and",len(seen),"original images, SHA-256",meta["sha256"])
else:
    raise SystemExit("Invalid command")
PY
}
if [[ "$1" == --verify-source ]]; then probe check "$2" "$here"; exit 0; fi
[[ "$(uname -s)" == Darwin ]] || { echo 'macOS 14+ required' >&2; exit 2; }
root="$(cd "$1" && pwd -P)"
work="$(mktemp -d -t dogscLessons)"
cleanup() {
    case "$work" in */dogscLessons.*) rm -rf -- "$work" ;; esac
}
trap cleanup EXIT
probe build "$root" "$here" "$2" "$work"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 \
    -parse-as-library "$work/Lessons.swift" -o "$work/sample"
"$work/sample" "$work"
probe pack "$root" "$here" "$2" "$work"

