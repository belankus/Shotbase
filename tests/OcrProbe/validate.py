"""Run from repository root using the M4.0.1 test environment."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import uuid

import psutil
from rapidfuzz.distance import Levenshtein
from compare import CASES, OUT

token = "Shotbase-M47-" + uuid.uuid4().hex
home = Path("tests/.runs", token).resolve()
inbox = home / "Inbox"
inbox.mkdir(parents=True)
for case in CASES:
    for theme in ("light", "dark"):
        shutil.copy(OUT / f"{case}-{theme}.png", inbox)


def hashes():
    return {p.name: hashlib.sha256(p.read_bytes()).digest() for p in inbox.iterdir()}


def call(method, **params):
    for attempt in range(200):
        try:
            stream = open(rf"\\.\pipe\{token}", "r+b", buffering=0)
            break
        except OSError as exc:
            if exc.errno not in (2, 22, 13) or attempt == 199:
                raise
            time.sleep(.025)
    with stream as pipe:
        pipe.write(json.dumps(dict(v=1, id=1, method=method, params=params)).encode()+b"\n")
        reply = json.loads(pipe.readline())
        assert "error" not in reply, reply.get("error")
        return reply["result"]


def run(proc):
    before = hashes()
    for _ in range(100):
        try:
            shots = call("shots.list")["items"]
            break
        except FileNotFoundError:
            time.sleep(.1)
    else:
        raise TimeoutError("agent")
    assert len(shots) == 10 and call("ocr.status")["mode"] == "off"
    db = home / "library.db"
    size = db.stat().st_size
    call("ocr.configure", mode="new")
    for enhanced in (False, True):
        for group, lines in CASES.items():
            truth = " ".join(lines)
            errors = 0
            count = 0
            for shot in shots:
                if not shot["name"].startswith(group+"-"):
                    continue
                count += 1
                params = dict(shotId=shot["id"])
                call("ocr.enhance" if enhanced else "ocr.enqueue", **params)
                for _ in range(1000):
                    row = call("ocr.get", **params)
                    if row["status"] not in ("queued", "processing"):
                        break
                    time.sleep(.1)
                assert row["status"] == "indexed" and row["engine"].startswith(
                    "paddle/" if enhanced else "windows/"), row["error"]
                errors += Levenshtein.distance(truth, " ".join(row["text"].split()))
            assert count == 2
            print("Paddle" if enhanced else "Windows", group, errors, "/", 2*len(truth))
    print("DB bytes before/after", size, db.stat().st_size)
    assert "tangkapan" not in json.dumps(call("shots.list")).lower()
    assert "tangkapan" not in json.dumps(call("ocr.status")).lower()
    call("ocr.configure", mode="off")
    assert len(call("ocr.search", terms=["tangkapan"])["hits"]) == 2
    call("ocr.clear")
    assert not call("ocr.search", terms=["tangkapan"], preview=True)["hits"]
    assert all(not call("ocr.get", shotId=s["id"])["text"] for s in shots)
    assert before == hashes()
    print("PASS privacy and original hashes")
    content = db.read_bytes().lower()
    for term in (b"tangkapan", b"pembayaran", b"notification", b"pratinjau"):
        assert term not in content, "Residual OCR token after clear"
    print("PASS no sampled OCR tokens in active database")
    state = call("ocr.configure", mode="new")
    assert not state["queued"] and not state["processing"]
    print("Idle with new-only OCR enabled, on battery", state["onBattery"])
    p = psutil.Process(proc.pid)
    time.sleep(3)
    p.cpu_percent()
    print("Idle 30s CPU (one core %)", p.cpu_percent(interval=30),
          "RSS MiB", round(p.memory_info().rss/2**20, 2))


if __name__ == "__main__":
    exe = Path(sys.argv[1]).resolve()
    env = dict(os.environ, SHOTBASE_ENHANCED_PYTHON=sys.executable, SHOTBASE_HOME=str(home))
    with subprocess.Popen([exe, token], cwd=home, env=env,
                          creationflags=subprocess.CREATE_NO_WINDOW) as child:
        try:
            run(child)
        finally:
            child.kill()
