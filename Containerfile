# Local LLM sandbox for an AMD RDNA4 GPU.
#
# server: Radiance (ROCm) serving the model. Runs with no network.
# proxy:  The only container with a network. Refuses local addresses.
# pi:     Pi coding agent, also used to download the model. Runs with no
#         network, only sockets to the other two containers.

########## Radiance Server ##########
# Setup socat package, which is needed to forward Radiance server traffic to
# the proxy container. Radiance container doesn't include socat or apt.
FROM docker.io/library/ubuntu:24.04 AS socat
RUN apt-get update \
 && apt-get install -y --no-install-recommends socat \
 && mkdir -p /opt/socat/lib \
 && cp /usr/bin/socat /opt/socat/ \
 && ldd /usr/bin/socat | awk '/=> \//{print $3}' | grep -v '/libc\.so' | xargs cp -Lt /opt/socat/lib

# Official Radiance server image, which includes ROCm and kernels for RDNA4 GPUs.
FROM docker.io/stilldeadcode/radiance:2.14.0@sha256:4ffffc0fc6415aedb17a276ee1eb28c2e49bb73b7756714040c02ae59ef571b2 AS server
COPY --from=socat /opt/socat /opt/socat

# Root inside the container only, to write to the socket volume.
USER 0

# Weights are put here by scripts/download-model.sh (see `just download-model`).
VOLUME /models

# server-entry and the config are mounted by the justfile, not part of the image.
ENTRYPOINT ["server-entry"]
CMD ["--config", "/etc/radiance.yaml"]

########## Proxy Server ##########
FROM quay.io/fedora/fedora-minimal:45 AS proxy
RUN dnf5 install -y --setopt=install_weak_deps=False python3 && dnf5 clean all
COPY proxy.py /proxy.py
ENTRYPOINT ["python3", "/proxy.py"]

########## Pi Coding Agent ##########
FROM quay.io/fedora/fedora-minimal:45 AS pi

ARG PI_VERSION=1.12.0
ARG PI_GUARDRAILS_VERSION=0.24.2
ARG PI_CONTEXT_VIEW_VERSION=0.11.0
ARG PI_PLAN_MODE_VERSION=0.68.0
ARG PI_ASK_USER_VERSION=0.18.0
RUN dnf5 install -y --setopt=install_weak_deps=False \
      bash ca-certificates curl diffutils fd-find findutils gawk git-core gzip jq \
      less nodejs24 nodejs24-bin nodejs24-full-i18n nodejs24-npm nodejs24-npm-bin patch procps-ng python3 ripgrep socat tar which \
 && dnf5 clean all \
 && npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@${PI_VERSION}" \
 && npm cache clean --force \
 && git config --system --add safe.directory /workspace

# Install Pi extensions, their config, and the appended system prompt. Podman
# copies /root from the image into the tmpfs that run-pi mounts there.
COPY pi/prompts/APPEND_SYSTEM.md /root/.pi/agent/APPEND_SYSTEM.md
COPY pi/extensions/ /root/.pi/agent/extensions/
RUN export NPM_CONFIG_IGNORE_SCRIPTS=true \
    && pi install "npm:@aliou/pi-guardrails@${PI_GUARDRAILS_VERSION}" \
    && pi install "npm:pi-context-view@${PI_CONTEXT_VIEW_VERSION}" \
    && pi install "npm:@narumitw/pi-plan-mode@${PI_PLAN_MODE_VERSION}" \
    && pi install "npm:pi-ask-user@${PI_ASK_USER_VERSION}"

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
