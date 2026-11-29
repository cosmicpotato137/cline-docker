ARG NODE_VERSION=22
ARG UV_VERSION=latest

FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

FROM node:${NODE_VERSION}-bookworm-slim

ARG CLINE_VERSION=latest
# npm packages providing stdio MCP servers. Installed globally so they start
# instantly instead of being fetched by `npx` on every container start.
ARG MCP_NPM_PACKAGES="@modelcontextprotocol/server-sequential-thinking @modelcontextprotocol/server-memory"
# Python packages providing stdio MCP servers, installed with `uv tool install`
# (e.g. "mcp-server-fetch mcp-server-time").
ARG MCP_PYTHON_PACKAGES=""
# Match the host user so files written to bind mounts get the right owner on
# Linux hosts. (Docker Desktop on macOS maps ownership automatically.)
ARG USER_UID=1000
ARG USER_GID=1000

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl git jq less openssh-client procps python3 ripgrep \
    && rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /uvx /usr/local/bin/
ENV UV_TOOL_DIR=/opt/uv/tools \
    UV_TOOL_BIN_DIR=/usr/local/bin \
    UV_PYTHON_PREFERENCE=only-system

# The cline package pulls in a prebuilt binary for the image's platform
# (linux x64 or arm64). Installed as root, so sessions can't modify it.
RUN npm install -g "cline@${CLINE_VERSION}" ${MCP_NPM_PACKAGES} \
    && npm cache clean --force \
    && for pkg in ${MCP_PYTHON_PACKAGES}; do uv tool install "$pkg"; done

RUN if [ "${USER_GID}" != "1000" ]; then groupmod -o -g "${USER_GID}" node; fi \
    && if [ "${USER_UID}" != "1000" ]; then usermod -o -u "${USER_UID}" node; fi \
    && mkdir -p /home/node/.cline /workspace \
    && chown -R node:node /home/node /workspace

COPY mcp-servers.json /opt/cline/mcp-servers.json
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh

USER node
WORKDIR /workspace

# Keep all Cline state (auth, settings, MCP servers, sessions) in one directory
# so a single volume persists it across containers.
#
# Sandbox mode runs each session inside the cline process instead of a
# background hub daemon, so a session ends when you exit it. Its data
# directory is pointed at Cline's usual one, so nothing moves.
#
# A few commands (e.g. `cline config`) still start the hub. Its discovery
# record holds a PID and a localhost port that only mean something in this
# container, so keep it out of the config volume other containers may share.
#
# The image's cline is root-owned, so its self-updater could only fail.
ENV CLINE_DIR=/home/node/.cline \
    CLINE_SANDBOX=1 \
    CLINE_SANDBOX_DATA_DIR=/home/node/.cline/data \
    CLINE_MCP_SETTINGS_PATH=/home/node/.cline/data/settings/cline_mcp_settings.json \
    CLINE_HUB_DISCOVERY_PATH=/tmp/cline-hub/discovery.json \
    CLINE_NO_AUTO_UPDATE=1 \
    SHELL=/bin/bash

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["cline"]
