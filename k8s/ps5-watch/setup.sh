#!/bin/sh
# Init container: put the Python packages and the model on the volume, once.
# Both are pinned by hash. Later starts find them there and need no internet.
set -eu

want=$(sha256sum /app/requirements.txt | cut -c1-16)
if [ ! -e "/data/env/.done-$want" ]; then
  rm -rf /data/env
  pip install --no-cache-dir --disable-pip-version-check --quiet \
    --require-hashes --only-binary :all: --target /data/env -r /app/requirements.txt
  touch "/data/env/.done-$want"
fi

# DINOv2-small, 22M parameters (Meta, Apache-2.0). This ONNX export takes any
# input size; Xenova/dinov2-small only takes 224x224.
url=https://huggingface.co/onnx-community/dinov2-small/resolve/8b1f705a3a7f6f062f6bdd21986c1583d3ef105d/onnx/model.onnx
sum=f22797eabf810a75e41de68d378541ebea372122b25c4ce3ef25ff618250c20a
model=/data/dinov2-small.onnx
if ! echo "$sum  $model" | sha256sum -c - >/dev/null 2>&1; then
  python3 -c 'import sys, urllib.request as r; r.urlretrieve(*sys.argv[1:])' "$url" "$model.tmp"
  echo "$sum  $model.tmp" | sha256sum -c -
  mv "$model.tmp" "$model"
fi
echo "ready"
