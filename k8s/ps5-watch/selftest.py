"""Edited copies of a reference frame with a known answer.

These are drawn, not photographed: they show that the scores separate, not
that the detector survives every real evening. Real frames beat them.
"""

import cv2
import numpy as np


def cases(ref, outline):
    h, w = ref.shape[:2]
    rng = np.random.default_rng(0)
    x, y, bw, bh = cv2.boundingRect(outline)
    mask = np.zeros((h, w), np.uint8)
    cv2.fillPoly(mask, [outline], 255)

    def put(fill):
        a = cv2.GaussianBlur(mask, (0, 0), 2)[..., None] / 255.0
        return (ref * (1 - a) + fill * a).astype(np.uint8)

    def dark(i):
        return np.clip(i * 0.27 + rng.normal(0, 5, i.shape), 0, 255).astype(np.uint8)

    def night(i):
        g = cv2.cvtColor(i, cv2.COLOR_BGR2GRAY) * 0.8 + 10
        g = np.clip(g + rng.normal(0, 6, g.shape), 0, 255).astype(np.uint8)
        return cv2.merge([g] * 3)

    def shift(i, dx, dy):
        m = np.float32([[1, 0, dx], [0, 1, dy]])
        return cv2.warpAffine(i, m, (w, h), borderMode=cv2.BORDER_REFLECT)

    # Taken away: shadow under the shelf, white desk in front of it.
    yy, xx = np.mgrid[:h, :w]
    t = np.clip((yy - (y + 27 + (xx - x) * 0.36) - 25) / 40, 0, 1)[..., None]
    noise = rng.normal(0, 3, (h, w, 1))
    gone = put(np.array([48, 45, 46.0]) * (1 - t) + np.array([205, 203, 204.0]) * t + noise)

    slab = gone.copy()
    cv2.fillPoly(slab, [np.array([[400, 380], [375, 420], [700, 570], [760, 520]])], (120, 118, 116))
    hand = ref.copy()
    cv2.ellipse(hand, (x + bw - 115, y + bh - 28), (70, 130), 35, 0, 360, (140, 165, 205), -1)
    person = ref.copy()
    cv2.ellipse(person, (x + bw // 2, y + bh // 2), (330, 330), 0, 0, 360, (70, 60, 60), -1)
    moved = shift(ref, 14, 8)
    nudged = np.where((shift(mask, 14, 8) > 127)[..., None], moved, gone)

    yield "present", "as is", ref
    yield "present", "lights low", dark(ref)
    yield "present", "night (IR)", night(ref)
    yield "present", "bright", np.clip(ref * 1.25 + 15, 0, 255).astype(np.uint8)
    yield "present", "hand in front", hand
    yield "present", "nudged", nudged
    yield "absent", "gone", gone
    yield "absent", "gone, low", dark(gone)
    yield "absent", "gone, night", night(gone)
    yield "absent", "grey slab", slab
    yield "absent", "black object", put(np.full((h, w, 3), 25.0))
    yield "unknown", "camera moved", shift(ref, -260, 120)
    yield "unknown", "view blocked", person
    yield "unknown", "black picture", np.zeros_like(ref)
