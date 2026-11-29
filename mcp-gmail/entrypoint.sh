#!/bin/sh
# service-images/mcp-gmail/entrypoint.sh
#
# Sets the five envs quinnjr reads at startup, then exec's gmail-mcp with any
# args passed to the container. With no args (the compose-service default) it
# starts the HTTP server on $GMAIL_MCP_HOST:$GMAIL_MCP_PORT. With `auth` it
# runs the one-shot OAuth bootstrap (see Step 2 of the Phase 3 runbook).
set -eu
export GMAIL_MCP_HOST="${GMAIL_MCP_HOST:-0.0.0.0}"
export GMAIL_MCP_PORT="${GMAIL_MCP_PORT:-3016}"
export GMAIL_MCP_KEYRING="${GMAIL_MCP_KEYRING:-file}"
export GMAIL_MCP_CREDENTIALS="${GMAIL_MCP_CREDENTIALS:-/data/credentials.json}"
export GMAIL_MCP_ACCOUNTS_DIR="${GMAIL_MCP_ACCOUNTS_DIR:-/data/accounts}"
exec gmail-mcp "$@"
