"""Prints the reason and the crashed thread's top frames from an Apple .ips report."""
import json, sys
head, _, body = open(sys.argv[1], errors="replace").read().partition("\n")
d = json.loads(body)
print("process", d.get("procName"), "| exception", d.get("exception"), "| termination", d.get("termination"), "| asi", d.get("asi"))
img = d.get("usedImages", [])
t = d.get("threads", [])[d.get("faultingThread", 0)]
for f in t.get("frames", [])[:28]:
    i = f.get("imageIndex", -1)
    print("  ", (img[i].get("name") if 0 <= i < len(img) else "?"), f.get("symbol", hex(f.get("imageOffset", 0))), "+", f.get("symbolLocation", ""), f.get("sourceFile", ""), f.get("sourceLine", ""))
