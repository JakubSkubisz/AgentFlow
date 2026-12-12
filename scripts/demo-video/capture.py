"""Runs the watch tour in the Connect IQ simulator and captures its window with
timestamps (watch/NNNNN.png + frames.txt) and the tour markers (monkeydo.log).
Usage: capture.py <work dir> <tour .prg> <sdk dir>. Simulator only."""
import os, subprocess, sys, threading, time
S, prg, sdk = sys.argv[1], sys.argv[2], sys.argv[3]
frames = os.path.join(S, "watch"); os.makedirs(frames, exist_ok=True)
for f in os.listdir(frames): os.remove(os.path.join(frames, f))
log = open(os.path.join(S, "monkeydo.log"), "w")
p = subprocess.Popen([os.path.join(sdk, "bin", "monkeydo"), prg, "fr265"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
def reader():
    for line in p.stdout:
        log.write(f"{time.time():.3f} {line}"); log.flush()
threading.Thread(target=reader, daemon=True).start()
def winid():
    out = subprocess.run(["swift", os.path.join(os.path.dirname(os.path.abspath(__file__)), "winid.swift")], capture_output=True, text=True).stdout.split()
    return out[0] if out else None
time.sleep(1.0)
wid = winid()
idx = open(os.path.join(S, "frames.txt"), "w")  # frame number, capture time
t_end = time.time() + 82
n = 0
while time.time() < t_end:
    t = time.time()
    path = os.path.join(frames, f"{n:05d}.png")
    subprocess.run(["screencapture", "-x", "-o", f"-l{wid}", path])
    idx.write(f"{n} {t:.3f}\n"); idx.flush()
    n += 1
print("frames", n)
p.terminate()
