#!/usr/bin/env bash
set -euo pipefail

# -------------------------
# Super Setup Script (macOS)
# - clones repo
# - installs tools
# - fixes empty package.json in client/server
# - sets up DB (Neon auto or Docker or manual)
# - applies drizzle migrations, seeds
# - injects orchestrator scripts into root package.json
# - writes .vscode automation (multi-command + tasks + launch + keybinding)
# - writes Makefile + DEV_SETUP_MAC.md
# - optionally launches tmux session (server + client)
# -------------------------

REPO_URL="https://github.com/mdaumedia/ArchitectureDashboard.git"
PROJECT_DIR="$HOME/ArchitectureDashboard"
SCRIPTS_DIR="$HOME/dev/scripts"
SESSION="afripay-dev"

info() { printf "\n\033[1;34m%s\033[0m\n" "$1"; }
step() { printf "\n\033[1;32m==> %s\033[0m\n" "$1"; }

# ---------- helpers ----------
have(){ command -v "$1" >/dev/null 2>&1; }
prompt_yesno(){ local def="$1" msg="$2"; read -r -p "$msg [y/n] (default: $def): " ans; ans="${ans:-$def}"; case "$ans" in y|Y) echo "y";; *) echo "n";; esac; }

# ---------- detect architecture + Rosetta ----------
ARCH="$(uname -m)"
info "Detected architecture: $ARCH"
if [ "$ARCH" = "arm64" ]; then
  if ! /usr/bin/pgrep oahd >/dev/null 2>&1; then
    step "Installing Rosetta 2 (required for some x86 tools/images)..."
    /usr/sbin/softwareupdate --install-rosetta --agree-to-license || true
  else
    info "Rosetta 2 already installed"
  fi
fi

# ---------- Xcode CLI ----------
step "Ensure Xcode Command Line Tools"
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Installing Xcode Command Line Tools..."
  xcode-select --install || true
  echo "If the installer UI appeared, allow it to finish and re-run this script."
fi

# ---------- Homebrew + core CLIs ----------
step "Ensure Homebrew + core CLIs are installed"
if ! have brew; then
  info "Installing Homebrew..."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

# ensure correct brew shellenv for Apple Silicon vs Intel
if [ -d /opt/homebrew ]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
  grep -q '/opt/homebrew/bin/brew shellenv' "$HOME/.zprofile" 2>/dev/null || echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> "$HOME/.zprofile"
elif [ -x /usr/local/bin/brew ]; then
  eval "$(/usr/local/bin/brew shellenv)"
  grep -q '/usr/local/bin/brew shellenv' "$HOME/.zprofile" 2>/dev/null || echo 'eval "$(/usr/local/bin/brew shellenv)"' >> "$HOME/.zprofile"
fi

brew update || true
for pkg in git jq gh tmux node@20 pnpm; do
  if ! have "$pkg"; then
    info "Installing $pkg..."
    brew install "$pkg" || true
  else
    info "$pkg already installed"
  fi
done

# bun install via brew
if ! have bun; then
  brew install oven-sh/bun/bun || true
fi

# pnpm store-dir nicer default
pnpm config set store-dir "$HOME/.pnpm-store" >/dev/null 2>&1 || true

# ---------- GitHub CLI auth ----------
info "Checking GitHub CLI authentication"
if ! gh auth status >/dev/null 2>&1; then
  echo "Please authenticate GitHub via 'gh auth login' when prompted (web browser)."
  gh auth login || true
fi

# ---------- Clone or update repo ----------
step "Clone or update repo at $PROJECT_DIR"
if [ -d "$PROJECT_DIR/.git" ]; then
  info "Repository exists — pulling latest..."
  git -C "$PROJECT_DIR" pull --rebase || true
else
  git clone "$REPO_URL" "$PROJECT_DIR"
fi

cd "$PROJECT_DIR"

# ---------- Ensure root package.json exists ----------
if [ ! -f package.json ]; then
  step "Generating minimal root package.json"
  cat > package.json <<'EOF'
{
  "name": "architecture-dashboard",
  "version": "1.0.0",
  "private": true,
  "type": "module",
  "scripts": {
    "install:all": "pnpm install && pnpm --filter client install && pnpm --filter server install"
  }
}
EOF
fi

# ---------- Fix empty or invalid client/server package.json files ----------
fix_pkg_json() {
  local dir=$1
  if [ ! -d "$dir" ]; then
    mkdir -p "$dir"
  fi
  if [ ! -s "$dir/package.json" ]; then
    step "Writing default package.json for $dir"
    if [ "$dir" = "client" ]; then
      cat > "$dir/package.json" <<'EOF'
{
  "name": "architecture-dashboard-client",
  "version": "1.0.0",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview",
    "storybook": "storybook dev -p 6006",
    "test": "echo \"Add client tests\" && exit 0"
  },
  "dependencies": {},
  "devDependencies": {}
}
EOF
    else
      cat > "$dir/package.json" <<'EOF'
{
  "name": "architecture-dashboard-server",
  "version": "1.0.0",
  "private": true,
  "type": "module",
  "scripts": {
    "dev": "ts-node-dev --respawn --transpile-only src/index.ts",
    "build": "tsc -p tsconfig.json",
    "start": "node dist/index.js"
  },
  "dependencies": {},
  "devDependencies": {}
}
EOF
    fi
  else
    # test if valid JSON
    if ! node -e "JSON.parse(require('fs').readFileSync('$dir/package.json','utf8'))" >/dev/null 2>&1; then
      step "package.json in $dir is invalid JSON — backing up and replacing with default"
      mv "$dir/package.json" "$dir/package.json.bak.$(date +%s)"
      fix_pkg_json "$dir"
    else
      info "$dir/package.json looks valid"
    fi
  fi
}

fix_pkg_json "client"
fix_pkg_json "server"

# ---------- Install dependencies ----------
step "Installing root, client, server dependencies"
pnpm install
( cd client && pnpm install ) || true
( cd server && pnpm install ) || true

# Add common dev helpers to root (concurrently, cross-env, wait-on)
step "Adding orchestrator helper packages (concurrently, cross-env, wait-on)"
pnpm add -D concurrently cross-env wait-on || true

# ---------- Orchestrator scripts injection into root package.json ----------
step "Ensuring orchestrator scripts are present in root package.json"
node - <<'NODE_EOF'
const fs = require('fs');
const p = 'package.json';
const pkg = JSON.parse(fs.readFileSync(p,'utf8'));
pkg.scripts = pkg.scripts || {};
const want = {
  "dev:api": "pnpm --filter server --dir server dev",
  "dev:ui": "pnpm --filter client --dir client dev",
  "dev:api:inspect": "cross-env NODE_OPTIONS=--inspect=9229 pnpm --filter server --dir server dev",
  "dev:all": "concurrently -k -n API,UI -c auto \"pnpm dev:api\" \"pnpm dev:ui\"",
  "dev:all:debug": "concurrently -k -n API,UI -c auto \"pnpm dev:api:inspect\" \"pnpm dev:ui\"",
  "dev:all:wait": "concurrently -k -n API,UI,READY -c auto \"pnpm dev:api:inspect\" \"pnpm dev:ui\" \"wait-on tcp:5000 tcp:5173\""
};
let changed = false;
for(const k of Object.keys(want)){
  if(!pkg.scripts[k]){
    pkg.scripts[k]=want[k];
    changed=true;
  }
}
if(changed){
  fs.writeFileSync(p, JSON.stringify(pkg, null, 2));
  console.log('Injected orchestrator scripts into package.json');
}else{
  console.log('Orchestrator scripts already present');
}
NODE_EOF

# ---------- DB setup: Neon auto-create, Docker Postgres, or manual ----------
step "Database provisioning"
echo "Options:"
echo "  1) Neon auto-create (requires NEON_API_KEY env var)"
echo "  2) Start local Postgres (Docker)"
echo "  3) Paste DATABASE_URL manually"
read -r -p "Choose 1 / 2 / 3 (default 3): " DB_CHOICE
DB_CHOICE="${DB_CHOICE:-3}"

DATABASE_URL=""
if [ "$DB_CHOICE" = "1" ]; then
  if [ -z "${NEON_API_KEY:-}" ]; then
    echo "NEON_API_KEY is not set (export NEON_API_KEY=sk_...) - aborting Neon option"
    exit 1
  fi
  read -r -p "Neon project name [afripay-dev]: " NEON_PROJECT_NAME
  NEON_PROJECT_NAME="${NEON_PROJECT_NAME:-afripay-dev}"
  read -r -p "Neon region [aws-eu-central-1]: " NEON_REGION
  NEON_REGION="${NEON_REGION:-aws-eu-central-1}"
  read -r -p "Neon DB name [afripay]: " NEON_DBNAME
  NEON_DBNAME="${NEON_DBNAME:-afripay}"
  step "Creating Neon project and database..."
  # create project
  PROJECT_JSON=$(curl -sS -X POST "https://console.neon.tech/api/v2/projects" \
    -H "Authorization: Bearer $NEON_API_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"name\":\"$NEON_PROJECT_NAME\",\"region_id\":\"$NEON_REGION\"}" )
  PROJECT_ID=$(echo "$PROJECT_JSON" | jq -r '.project.id // empty')
  if [ -z "$PROJECT_ID" ]; then
    echo "Failed creating Neon project: $PROJECT_JSON"
    exit 1
  fi
  # create database
  DB_JSON=$(curl -sS -X POST "https://console.neon.tech/api/v2/projects/$PROJECT_ID/databases" \
    -H "Authorization: Bearer $NEON_API_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"name\":\"$NEON_DBNAME\"}")
  DB_NAME_R=$(echo "$DB_JSON" | jq -r '.database.name // empty')
  if [ -z "$DB_NAME_R" ]; then
    echo "Failed creating Neon DB: $DB_JSON"
    exit 1
  fi
  # fetch connection URI
  CONN_JSON=$(curl -sS -X GET "https://console.neon.tech/api/v2/projects/$PROJECT_ID/connection_uri" \
    -H "Authorization: Bearer $NEON_API_KEY" \
    -H "Content-Type: application/json")
  URI=$(echo "$CONN_JSON" | jq -r '.connection_uri // empty')
  if [ -z "$URI" ]; then
    echo "Failed to fetch Neon connection URI: $CONN_JSON"
    exit 1
  fi
  DATABASE_URL="${URI%/*}/$NEON_DBNAME?sslmode=require"
  info "Neon DATABASE_URL prepared"
elif [ "$DB_CHOICE" = "2" ]; then
  if ! have docker; then
    echo "Docker not found. Install Docker Desktop or choose option 3"
    exit 1
  fi
  info "Starting Docker Postgres container 'afripay-pg'"
  docker rm -f afripay-pg >/dev/null 2>&1 || true
  docker run --name afripay-pg -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=afripay \
    -p 5432:5432 -d postgres:15-alpine
  sleep 5
  DATABASE_URL="postgresql://postgres:postgres@localhost:5432/afripay"
else
  read -r -p "Enter DATABASE_URL (postgresql://...): " DATABASE_URL
  if [ -z "$DATABASE_URL" ]; then
    echo "DATABASE_URL required. Exiting."
    exit 1
  fi
fi

# ---------- Write .env files ----------
step "Writing environment files"
cat > server/.env <<EOF
PORT=5000
NODE_ENV=development
DATABASE_URL="${DATABASE_URL}"
REPLIT_AUTH_SECRET="dev-secret"
EOF

cat > client/.env <<EOF
VITE_API_BASE_URL=http://localhost:5000
EOF

# ---------- Drizzle push + seed ----------
step "Applying DB schema using drizzle-kit (installing if necessary)"
cd server
pnpm add -D drizzle-kit --filter --workspace-root=false || true
# attempt drizzle push (ignore if fails)
if pnpm -s drizzle-kit push 2>/tmp/drizzle.err; then
  info "drizzle-kit push OK"
else
  info "drizzle-kit push reported issues (check /tmp/drizzle.err), continuing"
fi

if [ -f db/seed.ts ]; then
  info "Seeding database (db/seed.ts)"
  pnpm dlx tsx db/seed.ts || true
else
  info "No db/seed.ts found; skipping seed"
fi
cd ..

# ---------- Write .vscode configuration ------------
step "Writing .vscode configuration (multi-command + tasks + launch + keybindings)"
mkdir -p .vscode

cat > .vscode/extensions.json <<'EXT'
{
  "recommendations": [
    "ryuta46.multi-command",
    "dbaeumer.vscode-eslint",
    "esbenp.prettier-vscode",
    "bradlc.vscode-tailwindcss",
    "eamodio.gitlens",
    "ms-playwright.playwright",
    "ms-azuretools.vscode-docker"
  ]
}
EXT

cat > .vscode/settings.json <<'SET'
{
  "multiCommand.commands": [
    {
      "command": "multiCommand.devAllDebug",
      "interval": 300,
      "sequence": [
        { "command": "workbench.action.tasks.runTask", "args": "Dev: Orchestrator (API+UI+wait)" },
        "workbench.view.debug",
        { "command": "workbench.action.debug.start", "args": { "config": "Dev: API + UI (Attach + Chrome)" } }
      ]
    }
  ]
}
SET

cat > .vscode/tasks.json <<'TASK'
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "Dev: Orchestrator (API+UI+wait)",
      "type": "shell",
      "command": "pnpm dev:all:wait",
      "isBackground": true,
      "options": { "cwd": "${workspaceFolder}" },
      "problemMatcher": {
        "owner": "dev-orchestrator",
        "fileLocation": "absolute",
        "pattern": [{ "regexp": ".*", "file": 1, "location": 2, "message": 0 }],
        "background": { "activeOnStart": true, "beginsPattern": ".*", "endsPattern": ".*" }
      }
    }
  ]
}
TASK

cat > .vscode/launch.json <<'LAUNCH'
{
  "version": "0.2.0",
  "configurations": [
    {
      "name": "API: Attach (Node 9229)",
      "type": "pwa-node",
      "request": "attach",
      "port": 9229,
      "restart": true,
      "timeout": 20000,
      "skipFiles": ["<node_internals>/**", "**/node_modules/**"]
    },
    {
      "name": "UI: Chrome (Vite 5173)",
      "type": "pwa-chrome",
      "request": "launch",
      "url": "http://localhost:5173",
      "webRoot": "${workspaceFolder}/client",
      "runtimeArgs": ["--remote-allow-origins=*"]
    }
  ],
  "compounds": [
    {
      "name": "Dev: API + UI (Attach + Chrome)",
      "configurations": [
        "API: Attach (Node 9229)",
        "UI: Chrome (Vite 5173)"
      ]
    }
  ]
}
LAUNCH

cat > .vscode/keybindings.json <<'KEYB'
[
  { "key": "ctrl+cmd+d", "command": "multiCommand.devAllDebug", "when": "editorTextFocus" }
]
KEYB

# ---------- Makefile ----------
step "Writing Makefile (developer shortcuts)"
cat > Makefile <<'MAKE'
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
MAKE

# ---------- DEV_SETUP_MAC.md fallback ----------
if [ ! -f DEV_SETUP_MAC.md ]; then
  cat > DEV_SETUP_MAC.md <<'DOC'
# AfriPay / ArchitectureDashboard — Mac Dev Setup (auto-generated)

Follow the README and use 'make install' and 'make dev' for a quick start.
DOC
fi

# ---------- Final: ask to launch tmux (server + client) ----------
step "Setup finished"
LAUNCH_TMUX=$(prompt_yesno "y" "Launch dev servers in tmux now (server + client)?")
if [ "$LAUNCH_TMUX" = "y" ]; then
  if ! have tmux; then
    brew install tmux || true
  fi
  step "Launching tmux session: $SESSION"
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  tmux new-session -d -s "$SESSION" -c "$PROJECT_DIR/server" 'pnpm --filter server --dir server dev'
  tmux split-window -h -t "$SESSION" -c "$PROJECT_DIR/client" 'pnpm --filter client --dir client dev'
  tmux select-pane -t 0
  tmux resize-pane -x 80
  tmux attach -t "$SESSION"
else
  info "You can start everything later with 'make install' then 'make dev', or run 'pnpm dev:all:debug'."
fi

info "Super setup completed. If you need the script to also patch Replit-specific code into local-friendly alternatives (Lucia auth, remove preset users, etc.), tell me and I'll prepare the automated code patch next."
