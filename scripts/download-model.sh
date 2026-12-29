#!/bin/bash
# Downloads the model to /models through the proxy, skipping finished files.
set -euo pipefail
base=https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/3260a77d6f04ad2a5b227b1915b6a1d148140fad/UD-IQ4_XS
while read -r sha256 file; do
    [ -e "/models/$file" ] && continue
    echo "Downloading $file"
    curl -fL --progress-bar --retry 5 --retry-all-errors --retry-connrefused \
        -C - -o "/models/$file.part" "$base/$file"
    echo "Verifying $file"
    if ! echo "$sha256  /models/$file.part" | sha256sum --check --quiet; then
        rm "/models/$file.part"
        echo "Checksum mismatch, deleted. Run the download again." >&2
        exit 1
    fi
    mv "/models/$file.part" "/models/$file"
done <<'FILES'
9ac1d6d207656af457571f7acd06896f0af1a71c40cd14ea1c99d2c1d2bd1832 Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf
419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf
FILES
