# service-images/mcp-gmail/Dockerfile
#
# Self-hosted Gmail MCP for Phase 3. Based on quinnjr/gmail-mcp, pinned to a
# specific upstream SHA and vendored-patched to (1) narrow the OAuth scope to
# gmail.modify only, and (2) pin the OAuth-callback port so bootstrap can
# SSH-tunnel into it. See patches.diff for both hunks and
# ~/self-hosted-ai-phase3-runbook.md for the full design.

ARG NODE_IMAGE=node:22-slim
ARG GMAIL_MCP_REV=04a384fa92a2595fe7436d7cbca63e953574a3fa

FROM ${NODE_IMAGE} AS builder
ARG GMAIL_MCP_REV
RUN apt-get update \
 && apt-get install -y --no-install-recommends git patch ca-certificates \
 && rm -rf /var/lib/apt/lists/*
RUN corepack enable && corepack prepare pnpm@11.24.0 --activate
WORKDIR /build
RUN git clone https://github.com/quinnjr/gmail-mcp.git . \
 && git checkout "${GMAIL_MCP_REV}"
COPY patches.diff /build/patches.diff
RUN patch -p1 < patches.diff
RUN pnpm install --frozen-lockfile
RUN pnpm build

FROM ${NODE_IMAGE} AS runtime
# Reuse the `node` user that node:22-slim ships at uid=1000/gid=1000 — matches
# `rsteenbu` on n100d so the mounted ./accounts/ volume is writable without
# EACCES. (Attempting to groupadd/useradd uid=1000 fails because it's taken.)
WORKDIR /app
COPY --from=builder --chown=1000:1000 /build/node_modules /app/node_modules
COPY --from=builder --chown=1000:1000 /build/dist         /app/dist
COPY --from=builder --chown=1000:1000 /build/package.json /app/package.json
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
# quinnjr's src/index.ts starts with `#!/usr/bin/env node`; tsc preserves the
# shebang in dist/index.js, so the symlink works as a bin.
RUN chmod +x /usr/local/bin/entrypoint.sh /app/dist/index.js \
 && ln -s /app/dist/index.js /usr/local/bin/gmail-mcp
USER node
WORKDIR /data
EXPOSE 3016
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
