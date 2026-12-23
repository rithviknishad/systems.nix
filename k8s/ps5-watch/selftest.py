"""Edited copies of the reference frames with a known answer.

These are drawn, not photographed: they show that the scores separate, not
that the detector survives every real evening. Real frames beat them.
"""

import cv2
import numpy as np


def cases(refs, outline):
    rng = np.random.default_rng(0)
    h, w = next(iter(refs.values())).shape[:2]
    x, y, bw, bh = cv2.boundingRect(outline)
    mask = np.zeros((h, w), np.uint8)
    cv2.fillPoly(mask, [outline], 255)
    mask = cv2.dilate(mask, np.ones((7, 7)))
    soft = cv2.GaussianBlur(mask, (0, 0), 2)[..., None] / 255.0
    yy, xx = np.mgrid[:h, :w]
    front = np.clip((yy - (y + 27 + (xx - x) * 0.36) - 25) / 40, 0, 1)[..., None]

    def clip(i):
        return np.clip(i, 0, 255).astype(np.uint8)

    def put(ref, fill):
        return clip(ref * (1 - soft) + fill * soft)

    def gone(ref):
        # Desk from in front of the PS5, in shadow towards the shelf. Taken
        # from the picture itself, so it has that picture's light.
        desk = cv2.GaussianBlur(np.roll(ref, (-125, 95), (0, 1)), (0, 0), 6)
        return put(ref, desk * 0.35 * (1 - front) + desk * front)

    def dim(i, k):
        return clip(i * k + rng.normal(0, 3, i.shape))

    def grey(i):
        g = cv2.cvtColor(i, cv2.COLOR_BGR2GRAY) * 0.8 + 10
        return cv2.merge([clip(g + rng.normal(0, 6, g.shape))] * 3)

    def shift(i, dx, dy):
        m = np.float32([[1, 0, dx], [0, 1, dy]])
        return cv2.warpAffine(i, m, (w, h), borderMode=cv2.BORDER_REFLECT)

    def blob(i, centre, axes, shade):
        i = i.copy()
        colour = tuple(float(c) for c in i.reshape(-1, 3).mean(0) * shade)
        cv2.ellipse(i, centre, axes, 35, 0, 360, colour, -1)
        return i

    def blend(a, b, k):
        # Light adds up linearly: picture a plus a fraction k of picture b.
        s = (a / 255.0) ** 2.2 + k * (b / 255.0) ** 2.2
        return clip((s / np.percentile(s, 99)).clip(0, 1) ** (1 / 2.2) * 255)

    middle = (x + bw // 2, y + bh // 2)
    for n, ref in refs.items():
        off = gone(ref)
        yield "present", f"{n} as is", ref
        yield "present", f"{n} bumped 10 px", shift(ref, 10, -6)
        yield "present", f"{n} hand in front", blob(ref, (x + bw - 115, y + bh - 28), (70, 130), 1.3)
        nudged = np.where((shift(mask, 14, 8) > 127)[..., None], shift(ref, 14, 8), off)
        yield "present", f"{n} nudged", nudged
        yield "absent", f"{n} gone", off
        yield "absent", f"{n} something dark there", put(ref, ref.mean() * 0.2)
        yield "absent", f"{n} something plain there", put(ref, ref.mean() * 1.1)
        yield "unknown", f"{n} camera moved", shift(ref, -260, 120)
        yield "unknown", f"{n} camera moved, gone", shift(off, -120, 60)
        yield "unknown", f"{n} view blocked", blob(ref, middle, (330, 330), 0.5)
        if ref.mean() > 60:  # a lit room: try less light, and infrared
            for k in (0.5, 0.2, 0.08):
                yield "present", f"{n} light x{k}", dim(ref, k)
                yield "absent", f"{n} light x{k}, gone", dim(off, k)
            yield "present", f"{n} grey (infrared)", grey(ref)
            yield "absent", f"{n} grey (infrared), gone", grey(off)
    yield "unknown", "black picture", np.zeros((h, w, 3), np.uint8)

    # Light between two references: the darker one plus some of the brighter.
    ordered = sorted(refs, key=lambda n: refs[n].mean())
    for a, b in zip(ordered, ordered[1:]):
        for k in (0.002, 0.006, 0.02, 0.06, 0.2):
            yield "present", f"{a} + {k} x {b}", blend(refs[a], refs[b], k)
            yield "absent", f"{a} + {k} x {b}, gone", blend(gone(refs[a]), gone(refs[b]), k)
