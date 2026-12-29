#!/bin/bash
# Downloads the model to /models through the proxy, skipping finished files.
set -euo pipefail
base=https://huggingface.co/StillDeadcode/qwen4-35b-a3b-iqr-v4/resolve/55a158458c48806f745b01dc5112ec418991bf88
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
0be3650d8392a75be74faf43388d913a2fe76331567e2d2672c9436bfacfd852 qwen4-35b-a3b-iq3r-v4-df2-1215.rad
FILES
