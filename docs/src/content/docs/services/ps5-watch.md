---
title: "ps5-watch"
description: "An experiment that checks, through the physical TeleICU camera, whether the PS5 is in its place, with a small open-weight vision model on mars's CPU and the answer on the status page."
sidebar:
  order: 14
---

An experiment: is the PS5 in its place? A pod on [mars](/platform/fleet/)
reads a frame from the physical TeleICU camera every 30 seconds, compares one
spot with a reference picture, and answers `GET /ps5`. Gatus asks it every
minute, so the answer is the `home/ps5` entry on
[status.rithviknishad.dev](https://status.rithviknishad.dev), and ntfy says
when it goes missing.

Everything is in `k8s/ps5-watch/`: `ps5watch.py` (camera, detector, HTTP),
`config.toml` (where to look, thresholds) and the manifests.

## The answer

```json
{"state": "present", "since": "2026-12-23T16:18:55Z", "latest": {"at": "2026-12-23T16:18:55Z", "state": "present", "ps5": 0.978, "around": 0.986, "ratio": 0.992}}
```

| `state` | Means | Gatus |
|---|---|---|
| `present` | The PS5 is where it belongs | up |
| `absent` | The view is fine, but something else (or nothing) is there, or something covers the PS5 completely | down |
| `unknown` | The camera is offline, frozen, moved or blocked, the light is unlike any reference, or there's no reference yet | down |

`state` changes only after 3 equal readings (about 90 seconds), so someone
leaning over the desk doesn't flip it. `latest` is the newest single reading.
Gatus alerts after 3 failed checks, so a missing PS5 reaches ntfy in about
five minutes.

The endpoint has no Ingress, and a NetworkPolicy lets only the `monitoring`
namespace in. No endpoint serves pictures.

## How it decides

The camera and the PS5's spot are both fixed, so there's nothing to search
for. [DINOv2-small](https://huggingface.co/onnx-community/dinov2-small) (22M
parameters, Apache-2.0) describes the area as a 42×30 grid of patches, and
each patch is compared with the same patch in the reference frame:

- The PS5 matches as well as the desk around it does: `present`.
- The desk matches well, the PS5 doesn't: `absent`.
- Anything else: `unknown`.

### In the dark

The first version compared the PS5's score with a fixed threshold. On
2026-12-24 the lights went off, and it answered `unknown` with the PS5 in
place; slightly more light would have made that `absent`. The camera doesn't
switch to infrared there: the picture stays in colour, very dark and noisy.
What helped, measured on those frames:

- **Compare the two scores with each other.** Different light lowers both
  alike (0.67 and 0.68), a missing PS5 lowers only its own. So the rule uses
  `ratio` = `ps5` / `around`, and `absent` also needs a view that matches a
  reference well.
- **Average ~4 seconds of video** (one stream segment, 100 frames) instead of
  taking one frame. The worst ratio with the PS5 in place went from 0.90 to
  0.96.
- **A reference taken in the dark** next to the daytime one: both scores went
  from about 0.67 to 0.95.

Brightening the picture or raising its contrast first (five variants) made no
difference or made it worse.

### Why not a language model that sees

Qwen 4's smallest open model found at the time is a 35B that wants about
22 GB of RAM, more than any node has free. Smaller Qwens do fit. On the same
14 pictures (one live frame and 13 edited copies of it) on avocado's CPU:

| Model | Correct | Per picture | RAM |
|---|---|---|---|
| **DINOv2-small against a reference** | 14/14 | ~1 s | ~0.4 GB |
| Qwen3.5-2B (Q4_K_M), asked yes/no | 13/14, missed the night picture | 30–55 s | 3.4 GB |
| Qwen3.5-0.8B (Q4_K_M), asked yes/no | 7/14, "no" to everything | ~13 s | 2.1 GB |

## Operating it

```sh
just ps5-deploy        # manifests + the sops Secret (the camera's stream ID)
just ps5-status        # pod, logged state changes, current answer
just ps5-check         # one fresh reading, without waiting for the loop
just ps5-calibrate     # save the current frame as a reference: PS5 in place!
just ps5-selftest      # the detector against edited copies of the reference
```

- **Wrong at some time of day?** Run `just ps5-calibrate` then, with the PS5
  in place. References add up, and the one whose surroundings look most like
  the current frame is used. No restart needed.
- **Camera or spot changed on purpose?** Redraw `roi` and `outline` in
  `config.toml`, `just ps5-deploy`, then `just ps5-calibrate --replace`.
- **Lost the volume?** Deploy and calibrate again. It holds only downloads
  (packages and model, pinned by hash) and the reference frames, so it has no
  backup.

:::caution[Not proven yet]
The PS5 in place is tested on real frames, lights on and off. The "gone"
pictures are still drawn onto real frames, so until it has really been taken
away once, the thresholds for `absent` in `config.toml` are a first guess.
:::

## Gotchas

- **ffmpeg can't open RTSPtoWeb's low-latency HLS for this camera**: its
  `init.mp4` is empty. `grab()` takes a whole segment and puts the codec
  parameters from `/codec` in front itself.
- **A frozen camera leaves an old playlist behind.** `grab()` waits for a
  segment newer than the first one it sees, so a stale picture reads as
  `unknown`, not as `present` forever.
- **Reference frames are photos of a private room.** They exist only on the
  pod's volume. Keep them out of the repo.
