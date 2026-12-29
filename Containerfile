# Local LLM sandbox for an AMD RDNA4 GPU.
#
# server: llama.cpp (ROCm) serving the model. Runs with no network.
# proxy:  The only container with a network. Refuses local addresses.
# pi:     Pi coding agent, also used to download the model. Runs with no
#         network, only sockets to the other two containers.

########## llama.cpp Installation ##########
# Pre-built llama.cpp with ROCm included for RDNA4 GPUs (gfx120X). Fedora 45's
# own llama-cpp package is too old: Qwen4 needs b12969 or newer.
FROM quay.io/fedora/fedora-minimal:45 AS llama
ARG LLAMA_RELEASE=b1420
ARG LLAMA_SHA256=4b793ec50b8360bf8482a5ed845d2cbe6838f0946db74bb85f37f8b0b426a9c9
RUN dnf5 install -y --setopt=install_weak_deps=False unzip && dnf5 clean all
RUN curl -fsSL --retry 5 -o /tmp/llama.zip "https://github.com/lemonade-sdk/llamacpp-rocm/releases/download/${LLAMA_RELEASE}/llama-${LLAMA_RELEASE}-ubuntu-rocm-gfx120X-x64.zip" \
 && echo "${LLAMA_SHA256}  /tmp/llama.zip" | sha256sum --check \
 && unzip -q /tmp/llama.zip -d /opt/llama \
 && chmod +x /opt/llama/llama-server \
 && rm /tmp/llama.zip

########## llama.cpp Server ##########
FROM quay.io/fedora/fedora-minimal:45 AS server
RUN dnf5 install -y --setopt=install_weak_deps=False \
      elfutils-libelf libatomic libdrm libgomp numactl-libs openssl-libs zlib-ng-compat \
 && dnf5 clean all
COPY --from=llama /opt/llama /opt/llama

# Weights are put here by scripts/download-model.sh (see `just download`).
VOLUME /models

# Listen on a Unix socket only, clearing any left over from a previous run.
ENV LLAMA_ARG_HOST=/run/model/model.sock
ENTRYPOINT ["/bin/sh", "-c", "rm -f /run/model/model.sock; exec /opt/llama/llama-server \"$@\"", "llama-server"]
# Anything passed after the image name in `podman run` replaces this list.
# Keep -c equal to contextWindow in pi/models/qwen4-35b-a3b.json. A larger
# context needs more VRAM; lower --moe-cache-mib to make room for it.
CMD ["-m", "/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf", \
     "--alias", "qwen4-35b-a3b", \
     "--device", "ROCm0", "-ngl", "99", "--fit", "off", \
     "--cpu-moe", "--moe-cache-mib", "6144", \
     "--load-mode", "mmap", "--lazy-mode", "on", \
     "-ot", "per_layer_token_embd=CPU", \
     "-c", "131072", "-np", "1", "-fa", "on", "-b", "2048", "-ub", "2048", \
     "--spec-type", "draft-mtp", "--spec-draft-n-max", "2", \
     "--jinja", "--temp", "1.0", "--top-p", "0.95", "--top-k", "20", "--min-p", "0"]

########## Proxy Server ##########
FROM quay.io/fedora/fedora-minimal:45 AS proxy
RUN dnf5 install -y --setopt=install_weak_deps=False python3 && dnf5 clean all
COPY proxy.py /proxy.py
ENTRYPOINT ["python3", "/proxy.py"]

########## Pi Coding Agent ##########
FROM quay.io/fedora/fedora-minimal:45 AS pi

ARG PI_VERSION=1.12.0
RUN dnf5 install -y --setopt=install_weak_deps=False \
      bash ca-certificates curl diffutils fd-find findutils gawk git-core gzip jq \
      less nodejs24 nodejs24-bin nodejs24-full-i18n nodejs24-npm nodejs24-npm-bin patch procps-ng python3 ripgrep socat tar which \
 && dnf5 clean all \
 && npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
 && npm cache clean --force \
 && git config --system --add safe.directory /workspace

# PI_OFFLINE only disables Pi's startup calls to pi.dev.
ENV PI_OFFLINE=1 \
    PI_CODING_AGENT_SESSION_DIR=/sessions

# The container has no network. These ports exist only inside it, and
# scripts/sandbox-entry.sh forwards them to the mounted sockets.
ENV HTTP_PROXY=http://127.0.0.1:13128 HTTPS_PROXY=http://127.0.0.1:13128 \
    http_proxy=http://127.0.0.1:13128 https_proxy=http://127.0.0.1:13128 \
    NO_PROXY=localhost,127.0.0.1 no_proxy=localhost,127.0.0.1 \
    NODE_USE_ENV_PROXY=1

VOLUME /sessions
WORKDIR /workspace
# sandbox-entry is mounted from scripts/ by the justfile, not part of the image.
ENTRYPOINT ["sandbox-entry", "pi", "--provider", "local", "--model", "qwen4-35b-a3b"]
CMD ["--thinking", "high"]
