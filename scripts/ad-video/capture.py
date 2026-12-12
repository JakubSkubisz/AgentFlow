"""Runs the watch ad script (AdTour.mc) in the Connect IQ simulator and captures its window
with timestamps (watch/NNNNN.png + frames.txt) and the "AD n" markers (monkeydo.log).
Usage: capture.py <work dir> <ad .prg> <sdk dir> <winid.swift>. Simulator only."""
import os, subprocess, sys, threading, time
S, prg, sdk, winid_swift = sys.argv[1:5]
frames = os.path.join(S, "watch"); os.makedirs(frames, exist_ok=True)
for f in os.listdir(frames): os.remove(os.path.join(frames, f))
log = open(os.path.join(S, "monkeydo.log"), "w")
done = threading.Event()
p = subprocess.Popen([os.path.join(sdk, "bin", "monkeydo"), prg, "fr265"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
def reader():
    for line in p.stdout:
        log.write(f"{time.time():.3f} {line}"); log.flush()
        if line.startswith("AD END"): done.set()
threading.Thread(target=reader, daemon=True).start()
wid = None
for _ in range(10):   # the window must be on screen (bring the simulator forward if it is hidden)
    time.sleep(1.0)
    out = subprocess.run(["swift", winid_swift], capture_output=True, text=True).stdout.split()
    if out: wid = out[0]; break
    subprocess.run(["open", "-a", os.path.join(sdk, "bin", "ConnectIQ.app")])
if wid is None: sys.exit("Connect IQ simulator window not on screen")
idx = open(os.path.join(S, "frames.txt"), "w")
n, t_end = 0, time.time() + 120
while time.time() < t_end:
    t = time.time()
    subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", os.path.join(frames, f"{n:05d}.png")])
    idx.write(f"{n} {t:.3f}\n"); idx.flush()
    n += 1
    if done.is_set():
        t_end = min(t_end, time.time() + 1.5)
print("frames", n)
p.terminate()
