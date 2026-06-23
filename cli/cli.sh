#!/usr/bin/env bash

set -euo pipefail

# ─────────────────────────────────────────────
# CLI tools installer
# ─────────────────────────────────────────────

# Detect distro for package installation
if [ -f /etc/os-release ]; then
    . /etc/os-release
    DISTRO="${ID:-unknown}"
else
    DISTRO="unknown"
fi

# Helper: log a step, run it, and continue on failure
run_step() {
    local desc="$1"; shift
    echo "==> $desc"
    "$@" 2>/dev/null || echo "  [WARN] Failed: $desc (continuing)"
}

# ─────────────────────────────────────────────
# System packages
# ─────────────────────────────────────────────

case "$DISTRO" in
    ubuntu|debian|kali|pop|linuxmint|elementary|raspbian|zorin|linuxlight)
        run_step "Update apt"        apt-get update -y
        run_step "Install base deps" apt-get install -y \
            python3-venv python3-pip pipx git curl
        ;;
    arch|manjaro|endeavouros|garuda|cachyos)
        run_step "Update pacman"     pacman -Sy --noconfirm
        run_step "Install base deps" pacman -S --noconfirm --needed \
            python python-pip python-pipx git curl
        ;;
    fedora|rhel|centos|rocky|almalinux)
        run_step "Install base deps" dnf install -y \
            python3 python3-pip pipx git curl 2>/dev/null || \
        yum install -y python3 python3-pip git curl
        ;;
    *)
        echo "Distro '$DISTRO' not specifically handled — skipping system packages."
        ;;
esac

# ─────────────────────────────────────────────
# uv (fast Python package manager)
# ─────────────────────────────────────────────

if ! command -v uv &>/dev/null; then
    run_step "Install uv" curl -LsSf https://astral.sh/uv/install.sh | sh
fi

# ─────────────────────────────────────────────
# Node.js via nvm
# ─────────────────────────────────────────────

if ! command -v node &>/dev/null; then
    run_step "Install nvm" \
        curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.5/install.sh | bash
    export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
    # shellcheck source=/dev/null
    [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
    run_step "Install Node 24" nvm install 24
fi

# ─────────────────────────────────────────────
# Curl-installed AI CLIs
# ─────────────────────────────────────────────

curl_installs=(
    "kiro CLI|https://cli.kiro.dev/install|bash"
    "opencode|https://opencode.ai/install|bash"
    "open interpreter|https://www.openinterpreter.com/install|sh"
    "goose|https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh|bash"
    "mistral vibe|https://mistral.ai/vibe/install.sh|bash"
    "picocode|https://raw.githubusercontent.com/jondot/picocode/main/install.sh|sh"
    "copilot|https://gh.io/copilot-install|bash"
    "onecli|https://onecli.sh/install|sh"
    "bun|https://bun.sh/install|bash"
)

for entry in "${curl_installs[@]}"; do
    IFS='|' read -r name url shell_bin <<< "$entry"
    run_step "Install $name" bash -c "curl -fsSL '$url' | $shell_bin"
done

# ─────────────────────────────────────────────
# npm global packages
# ─────────────────────────────────────────────

if command -v npm &>/dev/null; then
    npm_pkgs=(
        darce-cli
        "@openhands/agent-canvas"
        cline
        "@earendil-works/pi-coding-agent"
        "@continuedev/cli"
        codebuff
        "@shareai-lab/kode"
        mini-kode
        "groq-code-cli@latest"
        codemachine
        "@just-every/code"
        "@letta-ai/letta-code"
    )
    for pkg in "${npm_pkgs[@]}"; do
        run_step "npm install $pkg" npm i -g "$pkg"
    done
fi

# ─────────────────────────────────────────────
# pipx packages
# ─────────────────────────────────────────────

if command -v pipx &>/dev/null; then
    pipx ensurepath
    pipx_pkgs=(
        aider-install
        ra-aid
        devon_agent
    )
    for pkg in "${pipx_pkgs[@]}"; do
        run_step "pipx install $pkg" pipx install "$pkg"
    done
fi

# ─────────────────────────────────────────────
# Git-cloned projects
# ─────────────────────────────────────────────

CLONE_DIR="${HOME}/ai-tools"
mkdir -p "$CLONE_DIR"

clone_and_setup() {
    local name="$1" repo="$2" setup_cmd="$3"
    local dest="$CLONE_DIR/$name"
    if [ ! -d "$dest" ]; then
        run_step "Clone $name" git clone "$repo" "$dest"
    else
        echo "  [skip] $name already cloned"
    fi
    if [ -n "$setup_cmd" ]; then
        run_step "Setup $name" bash -c "cd '$dest' && $setup_cmd"
    fi
}

clone_and_setup "trae-agent" \
    "https://github.com/bytedance/trae-agent.git" \
    "uv sync --all-extras"

clone_and_setup "free-code" \
    "https://github.com/paoloanzn/free-code.git" \
    "command -v bun &>/dev/null && bun build || true"

# uv tool
if command -v uv &>/dev/null; then
    run_step "uv install kodo-agent" uv tool install kodo-agent
fi

echo "Fin."
