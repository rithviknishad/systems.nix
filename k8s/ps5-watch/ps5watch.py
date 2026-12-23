"""Is the PS5 in its place? Local check on the physical TeleICU camera.

The camera and the PS5's spot are both fixed, so this is a comparison, not a
search: DINOv2-small turns the area into a grid of patch features, and each
patch is compared with the same patch in a reference frame.

  the PS5 matches as well as its surroundings do     -> present
  the surroundings match well, the PS5 doesn't       -> absent
  anything else (camera moved or blocked, odd light) -> unknown

Other light lowers both scores together, so the rule looks at their ratio.

  serve       keep reading, answer GET /ps5 (what the Deployment runs)
  check       one reading (exit code 0 present, 1 absent, 2 unknown)
  calibrate   save the current frame as a reference (PS5 in place!)
  selftest    run the detector on edited copies of the reference

Docs: docs/src/content/docs/services/ps5-watch.md
"""

import argparse
import base64
import json
import os
import re
import struct
import signal
import sys
import threading
import time
import tomllib
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import av
import cv2
import numpy as np
import onnxruntime as ort

HERE = Path(__file__).parent
CONFIG = tomllib.loads((HERE / "config.toml").read_text())
# Reference frames are photos of a private room: they live on the volume only,
# never in the repo, and no endpoint serves them.
REFERENCES = Path(os.environ["PS5_WATCH_REFERENCES"])
MODEL = os.environ["PS5_WATCH_MODEL"]
STREAM_ID = os.environ["PS5_WATCH_STREAM_ID"]
EXIT = {"present": 0, "absent": 1, "unknown": 2}


class NoFrame(Exception):
    pass


# --- camera -------------------------------------------------------------------


def _get(url):
    with urllib.request.urlopen(url, timeout=20) as r:
        return r.read()


def grab():
    """The live view (BGR) from RTSPtoWeb, which holds the camera's password.

    It's the average of one video segment (~4 s, 100 frames): in the dark a
    single frame is mostly noise, and the scores swing with it.

    ffmpeg can't open this stream itself: RTSPtoWeb serves an empty init.mp4.
    So take a segment, and put the SPS/PPS from /codec in front.
    """
    base = f"{CONFIG['stream']['server']}/stream/{STREAM_ID}/channel/0"
    first, uri, last_error, deadline = None, None, None, time.monotonic() + 30
    try:
        # Wait for a segment newer than the first one listed: a frozen camera
        # leaves an old playlist behind, which would read as "present" forever.
        while time.monotonic() < deadline:
            # The stream is on demand: while the server is still dialling the
            # camera it drops requests, so an error here isn't final yet.
            try:
                playlist = _get(f"{base}/hlsll/live/index.m3u8").decode()
            except OSError as e:
                playlist, last_error = "", f" ({type(e).__name__})"
            segments = re.findall(r"^segment/\S+", playlist, re.M)
            if segments and first is None:
                first = segments[-1]
            elif segments and segments[-1] != first:
                uri = segments[-1]
                break
            time.sleep(0.5)
        if uri is None:
            raise NoFrame(f"no new frames from the camera{last_error or ''}")
        segment = _get(f"{base}/hlsll/live/{uri}")
        info = json.loads(_get(f"{base}/codec"))["payload"][0]["RecordInfo"]
    except (OSError, ValueError, KeyError, IndexError, TypeError) as e:
        raise NoFrame(f"stream server: {type(e).__name__}: {e}") from e

    start = b"\0\0\0\1"
    h264 = b"".join(start + base64.b64decode(x) for x in info["SPS"] + info["PPS"])
    i = 0
    while i + 8 <= len(segment):
        size, kind = struct.unpack(">I4s", segment[i : i + 8])
        if size < 8:
            break
        if kind == b"mdat":  # length-prefixed NAL units
            j = i + 8
            while j + 4 <= i + size:
                (n,) = struct.unpack(">I", segment[j : j + 4])
                h264 += start + segment[j + 4 : j + 4 + n]
                j += 4 + n
        i += size
    total, count = None, 0
    try:
        codec = av.CodecContext.create("h264", "r")
        for packet in [*codec.parse(h264), *codec.parse(None), None]:
            for frame in codec.decode(packet):
                picture = frame.to_ndarray(format="bgr24")
                total = picture.astype(np.uint32) if total is None else total + picture
                count += 1
    except av.FFmpegError as e:
        raise NoFrame(f"decode: {e}") from e
    if not count:
        raise NoFrame("segment held no picture")
    return (total / count).round().astype(np.uint8)


# --- detector -----------------------------------------------------------------


class Detector:
    PATCH = 14

    def __init__(self):
        opts = ort.SessionOptions()
        opts.intra_op_num_threads = CONFIG["detector"]["threads"]
        self.net = ort.InferenceSession(
            MODEL, opts, providers=["CPUExecutionProvider"]
        )
        self.x0, self.y0, self.x1, self.y1 = CONFIG["place"]["roi"]
        self.cols, self.rows = CONFIG["detector"]["grid"]
        w, h = CONFIG["place"]["frame"]
        mask = np.zeros((h, w), np.uint8)
        cv2.fillPoly(mask, [np.array(CONFIG["place"]["outline"])], 255)
        cover = cv2.resize(
            mask[self.y0 : self.y1, self.x0 : self.x1],
            (self.cols, self.rows),
            interpolation=cv2.INTER_AREA,
        )
        self.on_ps5, self.around = cover > 0.6 * 255, cover < 0.02 * 255
        self.files, self.refs = [], []
        self.refresh()

    def refresh(self):
        """Pick up references added by `calibrate` while `serve` runs."""
        files = sorted(REFERENCES.glob("*.png"))
        if files != self.files:
            self.refs = [self.features(cv2.imread(str(f))) for f in files]
            self.files = files

    def features(self, frame):
        w, h = CONFIG["place"]["frame"]
        if frame.shape[:2] != (h, w):
            raise NoFrame(f"expected {w}x{h}, got {frame.shape[1]}x{frame.shape[0]}")
        crop = cv2.resize(
            frame[self.y0 : self.y1, self.x0 : self.x1],
            (self.cols * self.PATCH, self.rows * self.PATCH),
            interpolation=cv2.INTER_AREA,
        )
        x = crop[..., ::-1] / 255.0
        x = (x - [0.485, 0.456, 0.406]) / [0.229, 0.224, 0.225]
        x = x.transpose(2, 0, 1)[None].astype(np.float32)
        f = self.net.run(None, {"pixel_values": x})[0][0, 1:]
        f = f.reshape(self.rows, self.cols, -1)
        return f / np.linalg.norm(f, axis=-1, keepdims=True)

    def _scores(self, live, ref):
        # Best match within one patch each way, so a nudge doesn't count.
        # Medians, so a hand or a cable over part of the PS5 doesn't either.
        p = np.pad(live, ((1, 1), (1, 1), (0, 0)))
        sims = [
            (p[dy : dy + self.rows, dx : dx + self.cols] * ref).sum(-1)
            for dy in range(3)
            for dx in range(3)
        ]
        best = np.max(sims, axis=0)
        return float(np.median(best[self.on_ps5])), float(np.median(best[self.around]))

    def read(self, frame):
        self.refresh()
        if not self.refs:
            raise NoFrame("no reference yet, run calibrate with the PS5 in place")
        live = self.features(frame)
        # The reference whose surroundings look most like now (day, night, ...).
        ps5, around = max((self._scores(live, r) for r in self.refs), key=lambda s: s[1])
        ratio = ps5 / max(around, 1e-6)
        yes, no = CONFIG["detector"]["present"], CONFIG["detector"]["absent"]
        state = "unknown"
        if around >= yes["around_min"] and ratio >= yes["ratio_min"]:
            state = "present"
        elif around >= no["around_min"] and ratio < no["ratio_max"]:
            state = "absent"
        return {
            "state": state,
            "ps5": round(ps5, 3),
            "around": round(around, 3),
            "ratio": round(ratio, 3),
        }


# --- commands -----------------------------------------------------------------


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def reading(detector):
    try:
        r = detector.read(grab())
    except NoFrame as e:
        r = {"state": "unknown", "reason": str(e)}
    return {"at": now(), **r}


class Watcher:
    """Reads in a loop and holds the last state it is sure about."""

    STALE = 180  # seconds without a finished reading: stuck

    def __init__(self):
        self.every = CONFIG["watch"]["every"]
        self.confirm = CONFIG["watch"]["confirm"]
        self.state, self.since, self.latest = "unknown", now(), None
        self.beat = time.monotonic()

    def run(self):
        detector, candidate, streak = Detector(), None, 0
        while True:
            r = reading(detector)
            streak = streak + 1 if r["state"] == candidate else 1
            candidate = r["state"]
            # Someone leaning over the desk shouldn't flip it: a change needs a
            # few equal readings. The first one after a start counts at once.
            if candidate != self.state and (
                self.latest is None or streak >= self.confirm
            ):
                print(json.dumps({"from": self.state, "to": candidate, **r}), flush=True)
                self.state, self.since = candidate, r["at"]
            self.latest, self.beat = r, time.monotonic()
            time.sleep(self.every)

    def alive(self):
        return time.monotonic() - self.beat < self.STALE

    def answer(self):
        # Never repeat an old answer as if it were current.
        state = self.state if self.alive() else "unknown"
        return {"state": state, "since": self.since, "latest": self.latest}


def cmd_serve(args):
    watcher = Watcher()

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path == "/ps5":
                code, body = 200, watcher.answer()
            elif self.path == "/healthz":
                ok = watcher.alive()
                code, body = (200 if ok else 503), {"ok": ok}
            else:
                code, body = 404, {"error": "try /ps5"}
            data = json.dumps(body).encode() + b"\n"
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):  # a line per probe is noise
            pass

    # As PID 1 Python ignores SIGTERM unless told otherwise.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    threading.Thread(target=watcher.run, daemon=True).start()
    ThreadingHTTPServer(("", 8080), Handler).serve_forever()


def cmd_check(args):
    r = reading(Detector())
    print(json.dumps(r))
    return EXIT[r["state"]]


def cmd_calibrate(args):
    frame = grab()
    REFERENCES.mkdir(parents=True, exist_ok=True)
    old = list(REFERENCES.glob("*.png")) if args.replace else []
    path = REFERENCES / time.strftime("%Y%m%d-%H%M%S.png", time.gmtime())
    # Renamed into place, so `serve` never loads half a picture.
    tmp = path.with_suffix(".tmp")
    tmp.write_bytes(cv2.imencode(".png", frame)[1].tobytes())
    tmp.rename(path)
    for f in old:
        f.unlink()
    print(f"saved {path}; references now: {len(list(REFERENCES.glob('*.png')))}")


def cmd_selftest(args):
    from selftest import cases

    detector, wrong, unsure = Detector(), 0, 0
    if not detector.files:
        sys.exit("no reference yet, run calibrate with the PS5 in place")
    refs = {f.stem: cv2.imread(str(f)) for f in detector.files}
    for want, name, image in cases(refs, np.array(CONFIG["place"]["outline"])):
        r = detector.read(image)
        # Not being sure is allowed, claiming the opposite isn't.
        verdict = "ok" if r["state"] == want else "WRONG"
        if verdict == "WRONG" and r["state"] == "unknown":
            verdict = "unsure"
        wrong += verdict == "WRONG"
        unsure += verdict == "unsure"
        print(
            f"{verdict:6} {name:42} want {want:8} got {r['state']:8}"
            f" ps5 {r['ps5']:.2f} around {r['around']:.2f} ratio {r['ratio']:.2f}"
        )
    print(f"{wrong} wrong, {unsure} unsure")
    return 1 if wrong else 0


def main():
    p = argparse.ArgumentParser(
        prog="ps5watch.py",
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("serve").set_defaults(run=cmd_serve)
    sub.add_parser("check").set_defaults(run=cmd_check)
    c = sub.add_parser("calibrate")
    c.add_argument("--replace", action="store_true", help="drop the older references")
    c.set_defaults(run=cmd_calibrate)
    sub.add_parser("selftest").set_defaults(run=cmd_selftest)
    args = p.parse_args()
    try:
        sys.exit(args.run(args))
    except NoFrame as e:
        sys.exit(f"no frame: {e}")


if __name__ == "__main__":
    main()
