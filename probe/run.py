"""Runs each line of probe/runs.txt in the simulator and records what the web process costs per second.

runs*.txt:  name | url | mode (-, scroll, pos:2000, reload:6; comma for several) | seconds | JS file under probe/js (or -)
"""
import base64, ctypes, os, pathlib, re, subprocess, sys, threading, time

HERE = pathlib.Path(__file__).parent
UDID, OUT = sys.argv[1], pathlib.Path(sys.argv[2])
OUT.mkdir(parents=True, exist_ok=True)
u64 = ctypes.c_uint64
NAMES = """user system pkg_wk int_wk pageins wired resident footprint start exit c_user c_system c_pkg c_int c_pagein c_elapsed
dr dw q0 q1 q2 q3 q4 q5 q6 billed serviced lwrites life_max instr cycles be se interval_max runnable""".split()


class RU(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [(n, u64) for n in NAMES]


lib = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)


def usage(pid):
    r = RU()
    return (r.footprint, r.life_max) if lib.proc_pid_rusage(pid, 4, ctypes.byref(r)) == 0 else None


def procs():
    out = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True).stdout
    res = {}
    for line in out.splitlines():
        m = re.match(r"\s*(\d+)\s+(.*)", line)
        if not m:
            continue
        pid, comm = int(m[1]), m[2]
        if "com.apple.WebKit." in comm and "CoreSimulator" in comm:
            res[pid] = comm.rsplit(".", 1)[-1]
        elif comm.endswith("/Probe.app/Probe"):
            res[pid] = "App"
    return res


def sim(*a):
    # A slow machine can hang on any of these for many minutes; a job that runs over its limit loses its whole log.
    try:
        return subprocess.run(["xcrun", "simctl", *a], capture_output=True, text=True, timeout=90)
    except subprocess.TimeoutExpired:
        print("   (simctl", a[0], "took over 90 s)", flush=True)


START = time.time()


def one(name, url, mode, secs, js):
    sim("terminate", UDID, "local.webprobe")
    time.sleep(1.5)
    code = (HERE / "js" / js).read_text() if js != "-" else ""
    env = dict(os.environ)
    env.update({
        "SIMCTL_CHILD_PROBE_URL": url, "SIMCTL_CHILD_PROBE_MODE": "" if mode == "-" else mode,
        "SIMCTL_CHILD_PROBE_JS": base64.b64encode(code.encode()).decode(),
        "SIMCTL_CHILD_PROBE_DUMP_AT": f"1,3,{int(secs)}", "SIMCTL_CHILD_PROBE_TOP": "1" if name.startswith(("base", "fix")) else "0",
    })
    before = set(procs())
    log = open(OUT / f"{name}.log", "w")
    p = subprocess.Popen(["xcrun", "simctl", "launch", "--console", UDID, "local.webprobe"], env=env, stdout=log, stderr=subprocess.STDOUT)
    t0 = time.time()
    series, peak, dumped = [], {}, False
    done = lambda: "END deaths" in (OUT / f"{name}.log").read_text(errors="replace")
    while time.time() - t0 < int(secs) * 2 + 70 and not done():
        now = {}
        for pid, kind in procs().items():
            u = usage(pid)
            if not u:
                continue
            mb = u[0] / 1048576
            now[kind] = max(now.get(kind, 0), mb)
            if pid not in before or kind != "WebContent":
                peak[kind] = max(peak.get(kind, 0), mb)
            if pid not in before:
                peak[kind + "_life"] = max(peak.get(kind + "_life", 0), u[1] / 1048576)
        series.append((time.time() - t0, now))
        if not dumped and time.time() - t0 > 12 and name.startswith(("base", "fix")):
            dumped = True
            for pid, kind in procs().items():
                if kind in ("WebContent", "GPU") and (usage(pid) or (0,))[0] > 60 * 1048576:
                    f = subprocess.run(["footprint", str(pid)], capture_output=True, text=True, timeout=60).stdout
                    (OUT / f"{name}.{kind}.{pid}.footprint.txt").write_text(f)
        time.sleep(0.35)
    sim("io", UDID, "screenshot", "--type=jpeg", str(OUT / f"{name}-end.jpg"))
    sim("terminate", UDID, "local.webprobe")
    try:
        p.wait(timeout=20)
    except subprocess.TimeoutExpired:
        p.kill()
    log.close()
    txt = (OUT / f"{name}.log").read_text(errors="replace")
    deaths = txt.count("WEB PROCESS DIED")
    (OUT / f"{name}.series.csv").write_text("\n".join(f"{t:.1f}," + ",".join(f"{k}={v:.0f}" for k, v in sorted(n.items())) for t, n in series))
    print(f"## {name:26s} peak web {peak.get('WebContent', 0):6.0f} MB (lifetime {peak.get('WebContent_life', 0):.0f})  gpu {peak.get('GPU', 0):6.0f} (lifetime {peak.get('GPU_life', 0):.0f})  app {peak.get('App', 0):6.0f}  deaths {deaths}", flush=True)
    for line in txt.splitlines():
        if any(w in line for w in ("LAYERS", "PEAK", "SERIES", "SECTION", "PAGE", "DIED", "fail", "bottom")):
            print("   " + line[:1500], flush=True)


runs = [l for l in (HERE / (sys.argv[3] if len(sys.argv) > 3 else "runs.txt")).read_text().splitlines() if l.strip() and not l.startswith("#")]
for r in runs:
    if time.time() - START > 38 * 60:
        print("!! out of time before", r, flush=True)
        break
    try:
        one(*[x.strip() for x in r.split("|")])
    except Exception as e:
        print("!!", r, repr(e), flush=True)
