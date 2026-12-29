set default-list

# Build all images
build: build-server build-proxy build-pi

# Build the Radiance server image.
build-server:
    podman build --target server -t llm-server "{{ justfile_directory() }}"

# Build the internet proxy image.
build-proxy:
    podman build --target proxy -t llm-proxy "{{ justfile_directory() }}"

# Build the Pi image.
build-pi:
    podman build --target pi -t llm-pi "{{ justfile_directory() }}"

# Download the target model.
download-model: proxy
    podman run --rm --init --network none \
        --cap-drop=all --security-opt no-new-privileges \
        --read-only --pids-limit 256 --memory 1g \
        -v llm-proxy-sock:/run/proxy:ro,z -v llm-models:/models:z \
        -v "{{ justfile_directory() }}/scripts/sandbox-entry.sh:/usr/local/bin/sandbox-entry:ro,z" \
        -v "{{ justfile_directory() }}/scripts/download-model.sh:/usr/local/bin/download-model:ro,z" \
        --entrypoint sandbox-entry llm-pi download-model

# Start the model server, downloading the model first if needed.
up: download-model
    podman run -d --replace --name llm-server --network none \
        --device /dev/kfd --device /dev/dri --security-opt label=disable --group-add keep-groups \
        --cap-drop=all --security-opt no-new-privileges --init --read-only \
        --security-opt seccomp="{{ justfile_directory() }}/radiance/seccomp.json" \
        -v llm-models:/models:ro -v llm-model-sock:/run/model:z \
        -v "{{ justfile_directory() }}/scripts/server-entry.sh:/opt/radiance/bin/server-entry:ro,z" \
        -v "{{ justfile_directory() }}/radiance/qwen4-35b-a3b.yaml:/etc/radiance.yaml:ro,z" llm-server

# Start the internet proxy if it isn't running.
[private]
proxy:
    podman ps -q --filter 'name=^llm-proxy$' | grep -q . || \
    podman run -d --replace --init --name llm-proxy \
        --cap-drop=all --security-opt no-new-privileges \
        --read-only --pids-limit 256 --memory 256m \
        -e DENY_IPS="$(ip -o addr | awk '{sub("/.*", "", $4); print $4}' | xargs)" \
        -v llm-proxy-sock:/run/proxy:z llm-proxy

# Stop the server and proxy.
down:
    podman rm -f --ignore llm-server llm-proxy

# Show the Radiance server logs.
logs:
    podman logs -f llm-server

# Show every internet request Pi made, allowed or refused.
proxy-logs:
    podman logs -t llm-proxy

# Check whether the model is loaded and ready.
health:
    podman run --rm --network none -v llm-model-sock:/run/model:ro,z --entrypoint curl llm-pi \
        -sS --fail-with-body --unix-socket /run/model/model.sock http://localhost/health

# List the GPUs the running server sees.
devices:
    podman logs llm-server | grep 'device:'

# Validate the Radiance config without starting the server.
check-config:
    podman run --rm --network none --read-only --cap-drop=all --entrypoint radiance \
        -v "{{ justfile_directory() }}/radiance/qwen4-35b-a3b.yaml:/etc/radiance.yaml:ro,z" \
        llm-server --config /etc/radiance.yaml --check

# Run Pi with internet and read-write access to a mounted workspace.
pi dir=invocation_directory(): proxy (run-pi dir "-v llm-proxy-sock:/run/proxy:ro,z")

# Run Pi without internet but with read-write access to a mounted workspace.
pi-offline dir=invocation_directory(): (run-pi dir)

[private]
run-pi dir *podman_args:
    #!/usr/bin/env bash
    set -euo pipefail
    dir=$(realpath -e -- {{ quote(dir) }})
    # :z relabels the whole tree for SELinux, so refuse / and $HOME or its parents.
    home=$(realpath -- "$HOME")
    if [[ "$dir" == / || "$home" == "$dir" || "$home" == "$dir"/* ]]; then
        echo "ERROR: Refusing to mount protected directory '$dir'."
        exit 1
    fi
    # Each project gets its own session history, named after its folder plus a
    # hash of its full path so that same-named folders don't share one.
    name=$(basename -- "$dir" | tr -c 'a-zA-Z0-9_.\n-' '_')
    sessions="llm-sessions-$name-$(printf %s "$dir" | sha256sum | cut -c1-12)"
    # Pi has no network. It gets $dir, its session history, the model server's
    # socket and, unless offline, the internet proxy's socket in podman_args.
    # Its model config is mounted read-only from pi/models, so edits to it apply
    # on the next run. Its root filesystem is read-only; /root and /tmp are discarded on exit.
    exec podman run --rm -it --init --network none \
        --cap-drop=all --security-opt no-new-privileges \
        --read-only --tmpfs /root --pids-limit 1024 --memory 6g \
        -v llm-model-sock:/run/model:ro,z {{ podman_args }} \
        -v "{{ justfile_directory() }}/scripts/sandbox-entry.sh:/usr/local/bin/sandbox-entry:ro,z" \
        -v "{{ justfile_directory() }}/pi/models/qwen4-35b-a3b.json:/root/.pi/agent/models.json:ro,z" \
        -v "$dir:/workspace:z" -v "$sessions:/sessions" llm-pi
