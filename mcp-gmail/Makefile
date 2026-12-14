SERVICE       := mcp-gmail
GMAIL_MCP_REV := 04a384fa92a2595fe7436d7cbca63e953574a3fa
# Short SHA used as the image tag; keep in sync with docker-compose.yml `image:`.
VERSION       := $(shell echo $(GMAIL_MCP_REV) | cut -c1-7)
AUTH_PORT     ?= 7777

.PHONY: build test up down logs restart bootstrap upgrade

build:
	docker-compose build --build-arg GMAIL_MCP_REV=$(GMAIL_MCP_REV)

test:
	# Smoke: binary loads (no module-load / syntax errors). With no accounts
	# configured gmail-mcp exits early on startup; we only reject load-time
	# failures (module resolution / syntax).
	! timeout 5 docker run --rm \
		-e GMAIL_MCP_KEYRING=file \
		-e GMAIL_MCP_CREDENTIALS=/nonexistent \
		-e GMAIL_MCP_ACCOUNTS_DIR=/nonexistent \
		local/gmail-mcp:$(VERSION) 2>&1 | \
		grep -qE 'ERR_MODULE_NOT_FOUND|SyntaxError|Cannot find module'
	@echo "✓ binary loads"

up:
	docker-compose up -d

down:
	docker-compose down

logs:
	docker-compose logs -f

restart:
	# `down && up -d` instead of `up -d --force-recreate` — docker-compose v1
	# trips `KeyError: 'ContainerConfig'` on buildkit-built images when a stale
	# container reference is in play. `down` removes it first, sidestepping the
	# bug.
	docker-compose down
	docker-compose up -d

bootstrap:
	# One-shot OAuth consent container (Step 2 of the Phase 3 runbook).
	# Requires: credentials.json present, accounts/ writable, SSH tunnel of
	# $(AUTH_PORT) open from your Mac back to this host.
	#
	# --network host (NOT -p) because quinnjr's OAuth server binds 127.0.0.1
	# inside the container, which Docker's port-forward can't reach. Sharing
	# the host netns makes that 127.0.0.1 the same loopback the SSH tunnel
	# forwards to.
	docker run --rm -it \
		-v "$(PWD)/credentials.json":/data/credentials.json:ro \
		-v "$(PWD)/accounts":/data/accounts \
		--network host \
		-e GMAIL_MCP_KEYRING=file \
		-e GMAIL_MCP_AUTH_PORT=$(AUTH_PORT) \
		-e GMAIL_MCP_CREDENTIALS=/data/credentials.json \
		-e GMAIL_MCP_ACCOUNTS_DIR=/data/accounts \
		local/gmail-mcp:$(VERSION) auth

upgrade:
	# Usage: make upgrade GMAIL_MCP_REV=<new-full-sha>
	# ALSO: edit docker-compose.yml `image:` to the new short SHA before `make up`.
	$(MAKE) build GMAIL_MCP_REV=$(GMAIL_MCP_REV)
	$(MAKE) test  GMAIL_MCP_REV=$(GMAIL_MCP_REV)
	$(MAKE) up
