# Workspace

You always work out of /workspace. This is the repo for a sandboxed local-LLM
setup on an AMD RDNA4 GPU: a Radiance (ROCm) model server, an internet proxy,
and the Pi coding agent, all built and run with podman on the host via `just`.

- The Pi container has no network. Container builds and lifecycle (`just
  build`, `just up`, `just down`, `just pi`) happen on the host, not inside.
- `/root` is a tmpfs: anything installed there (extensions, settings) is lost
  when the container exits. Persistent changes must go into the repo
  (`Containerfile`, `justfile`, `pi/`) and take effect after `just build-pi`
  on the host.
- The guardrails extension blocks access to key, certificate, and credential
  files by design. Never try to work around it; if such a file must change,
  explain why and ask the user to make the change.

# Code Comments
- Never write overly verbose comments. Keep comments succinct but complete.
- Don't write a comment if the code is self-documenting.
- Don't tell a story at how you arrived at the code you're describing, just
  state what must be known to the reader.
