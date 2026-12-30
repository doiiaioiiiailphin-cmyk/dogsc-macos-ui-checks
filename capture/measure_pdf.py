"""Read measured spans and geometry from the runner's temporary print surfaces.
Only numeric, text and style observations are retained. Never export a PDF, a
font file, or a glyph outline from the runner.
"""
from pathlib import Path
import json,sys,pymupdf

def read(path):
    with pymupdf.open(path) as doc:
        assert len(doc)==1
        page=doc[0]
        result=dict(page=list(page.rect),text=[],shapes=[],bitmaps=[],words=[])
        if path.stem.endswith("-text"):
            for x,y,r,t,label,*_ in page.get_text("words"):
                if label.strip():
                    result["words"].append(dict(label=label[:220],box=[x,y,r-x,t-y]))
        for b in page.get_text("dict",flags=pymupdf.TEXTFLAGS_DICT & ~pymupdf.TEXT_PRESERVE_IMAGES)["blocks"]:
            for line in b.get("lines",()):
                for s in line.get("spans",()):
                    if not s["text"].strip():
                        continue
                    x,y,r,t=s["bbox"]
                    c=s["color"]
                    result["text"].append(dict(label=s["text"][:220],box=[x,y,r-x,t-y],
                         font=dict(name=s["font"],points=s["size"],ascender=s["ascender"],
                                   descender=s["descender"],flags=s["flags"]),
                         baseline=s["origin"],textRGBA=[(c>>16)/255,((c>>8)&255)/255,(c&255)/255,s.get("alpha",255)/255]))
        for entry in page.get_drawings():
            rect=entry["rect"]
            if rect.width<.2 and rect.height<.2:continue
            item={k:entry[k] for k in ("width","color","fill","fill_opacity","stroke_opacity","lineCap","lineJoin","dashes","seqno") if entry.get(k)!=None}
            item["box"]=[rect.x0,rect.y0,rect.width,rect.height]
            item["type"]=entry["type"]
            item["segments"]=len(entry["items"])
            result["shapes"].append(item)
        for entry in page.get_image_info():
            result["bitmaps"].append({k:entry[k] for k in ("width","height","bbox")})
        return result

out=Path(sys.argv[1])
temp=Path(sys.argv[2])
count=0
for meta in sorted(out.rglob("*.json")):
    record=json.loads(meta.read_bytes())
    observed={}
    for mode in ("view","swift","document","text"):
        path=temp/(meta.stem+"-"+mode+".pdf")
        if not path.exists():continue
        try:observed[mode]=read(path)
        except Exception as err:print("Skipped",meta.stem,mode,type(err).__name__)
    if not observed:continue
    if "text" in observed:
        inventory=record["textInventory"]["lines"]
        for row in observed["text"]["text"]:
            x,y=row["baseline"]
            i=round((y-30)/48)
            if not 0<=i<len(inventory) or abs(y-(i*48+30))>12:continue
            line=inventory[i]
            x0,y0=line["baseline"]
            kx,ky=x0-8,y0-(i*48+30)
            copy=dict(row)
            copy["box"]=[row["box"][0]+kx,row["box"][1]+ky,*row["box"][2:]]
            copy["baseline"]=[x+kx,y+ky]
            line.setdefault("spans",[]).append(copy)
        for word in observed["text"]["words"]:
            x,y,w,h=word["box"]
            i=round((y+h*.75-30)/48)
            if not 0<=i<len(inventory) or abs(y+h*.75-(i*48+30))>12:continue
            line=inventory[i]
            x0,y0=line["baseline"]
            line.setdefault("words",[]).append(dict(label=word["label"],box=[x+x0-8,y+y0-(i*48+30),w,h]))
        print("Lines",len(inventory),"matched",sum("spans" in x for x in inventory),"unchanged",record["textInventory"]["observedSamePNG"])
        del observed["text"]
    record["printObservations"]=observed
    meta.write_text(json.dumps(record,ensure_ascii=False,separators=(",",":"),allow_nan=False),encoding="utf8")
    print(meta.stem,[(k,len(v["text"]),len(v["shapes"]),len(v["bitmaps"])) for k,v in observed.items()])
    count+=1
assert count>=1
