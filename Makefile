SHELL := /bin/bash
PROJECT_DIR := $(shell pwd)
CLIENT_DIR := $(PROJECT_DIR)/client
SERVER_DIR := $(PROJECT_DIR)/server
SESSION := afripay-dev

.PHONY: install
install:
	pnpm install
	cd $(CLIENT_DIR) && pnpm install
	cd $(SERVER_DIR) && pnpm install

.PHONY: db-push
db-push:
	cd $(SERVER_DIR) && pnpm add -D drizzle-kit && pnpm drizzle-kit push

.PHONY: seed
seed:
	@if [ -f "$(SERVER_DIR)/db/seed.ts" ]; then cd $(SERVER_DIR) && pnpm dlx tsx db/seed.ts; else echo "No seed script"; fi

.PHONY: dev
dev:
	@command -v tmux >/dev/null || (echo "tmux not installed"; exit 1)
	-tmux kill-session -t $(SESSION)
	tmux new-session -d -s $(SESSION) -c $(SERVER_DIR) 'pnpm dev'
	tmux split-window -h -t $(SESSION) -c $(CLIENT_DIR) 'pnpm dev'
	tmux select-pane -t 0
	tmux resize-pane -x 80
	tmux attach -t $(SESSION)

.PHONY: stop
stop:
	-tmux kill-session -t $(SESSION)
