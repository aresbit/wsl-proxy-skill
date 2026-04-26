#!/bin/bash
# WSL Proxy Fix & Configuration Script
# Features:
# 1. Diagnose proxy configurations
# 2. Clean proxy settings
# 3. Switch to SSH protocol
# 4. Test network connectivity
# 5. Auto-fix all issues
# 6. Configure WSL proxy from Windows host (--configure-wsl)
#
# Usage: ./wsl-proxy-fix.sh [--diagnose|--clean|--ssh|--test|--auto|--configure-wsl]
#        ./wsl-proxy-fix.sh --configure-wsl --distro Ubuntu-24.04 --port 7897

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; }
header(){ echo -e "\n${BLUE}==== $1 ====${NC}"; }

# Default values
DISTRO=""
PROXY_PORT="7897"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

show_usage() {
    cat << EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  --diagnose       Show all proxy-related configurations
  --clean          Remove proxy settings from git and environment
  --ssh            Convert HTTPS remote URLs to SSH
  --test           Test GitHub connectivity
  --auto           Run all fixes automatically
  --configure-wsl  Configure WSL proxy from Windows host
  --distro NAME    Target WSL distro (default: first running distro)
  --port PORT      Proxy port (default: 7897)
  -h, --help       Show this help message
EOF
    exit 0
}

# Parse arguments
ACTION=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --diagnose) ACTION="diagnose"; shift ;;
        --clean)    ACTION="clean"; shift ;;
        --ssh)      ACTION="ssh"; shift ;;
        --test)     ACTION="test"; shift ;;
        --auto)     ACTION="auto"; shift ;;
        --configure-wsl) ACTION="configure-wsl"; shift ;;
        --distro)   DISTRO="$2"; shift 2 ;;
        --port)     PROXY_PORT="$2"; shift 2 ;;
        -h|--help)  show_usage ;;
        *)          error "Unknown option: $1"; show_usage ;;
    esac
done

# ==================== Diagnostics ====================

diagnose() {
    header "Git Global Proxy"
    git config --global http.proxy 2>/dev/null && echo "  http.proxy: $(git config --global http.proxy)" || echo "  (not set)"
    git config --global https.proxy 2>/dev/null && echo "  https.proxy: $(git config --global https.proxy)" || echo "  (not set)"

    header "Git Local Proxy"
    git config --local http.proxy 2>/dev/null && echo "  http.proxy: $(git config --local http.proxy)" || echo "  (not set)"
    git config --local https.proxy 2>/dev/null && echo "  https.proxy: $(git config --local https.proxy)" || echo "  (not set)"

    header "Environment Variables"
    env | grep -i proxy || echo "  (no proxy env vars)"

    header "Git Remote URL"
    git remote -v 2>/dev/null || echo "  (no remote)"

    header "System Info"
    echo "  OS: $(uname -s -r 2>/dev/null || echo 'unknown')"
    echo "  Git: $(git --version 2>/dev/null || echo 'not found')"

    header "WSL Detection"
    if grep -q WSL /proc/version 2>/dev/null || grep -qi microsoft /proc/version 2>/dev/null; then
        echo "  Running inside WSL"
        echo "  Host IP (gateway): $(ip route | grep default | awk '{print $3}' 2>/dev/null || echo 'unknown')"
    elif command -v wsl.exe &>/dev/null; then
        echo "  Running on Windows with WSL available"
        wsl -l -v 2>/dev/null | head -10
    else
        echo "  Not running in WSL"
    fi
}

# ==================== Clean ====================

clean() {
    header "Cleaning Git Proxy"
    git config --global --unset http.proxy 2>/dev/null && info "Cleared global http.proxy" || warn "No global http.proxy"
    git config --global --unset https.proxy 2>/dev/null && info "Cleared global https.proxy" || warn "No global https.proxy"
    git config --local --unset http.proxy 2>/dev/null && info "Cleared local http.proxy" || warn "No local http.proxy"
    git config --local --unset https.proxy 2>/dev/null && info "Cleared local https.proxy" || warn "No local https.proxy"

    header "Cleaning Environment Variables"
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY
    info "Cleared proxy environment variables for current session"
    warn "To make permanent, remove proxy lines from ~/.bashrc or ~/.zshrc"
}

# ==================== SSH ====================

switch_to_ssh() {
    local remote_url
    remote_url=$(git config --get remote.origin.url 2>/dev/null || echo "")

    if [[ -z "$remote_url" ]]; then
        error "No remote origin configured"
        return 1
    fi

    header "Switching to SSH"

    if [[ "$remote_url" == https://github.com/* ]]; then
        local repo_path="${remote_url#https://github.com/}"
        repo_path="${repo_path%.git}"
        local ssh_url="git@github.com:${repo_path}.git"
        git remote set-url origin "$ssh_url"
        info "Switched: $remote_url -> $ssh_url"
    elif [[ "$remote_url" == https://gitlab.com/* ]]; then
        local repo_path="${remote_url#https://gitlab.com/}"
        repo_path="${repo_path%.git}"
        local ssh_url="git@gitlab.com:${repo_path}.git"
        git remote set-url origin "$ssh_url"
        info "Switched: $remote_url -> $ssh_url"
    else
        error "Cannot convert URL: $remote_url"
        echo "  Manual command: git remote set-url origin git@host:user/repo.git"
        return 1
    fi
}

# ==================== Test ====================

test_connection() {
    header "Testing GitHub Connectivity"

    echo -n "  curl https://github.com ... "
    if curl -sI --connect-timeout 5 https://github.com 2>/dev/null | head -1 | grep -q "200\|301\|302"; then
        echo -e "${GREEN}OK${NC}"
    else
        echo -e "${RED}FAILED${NC}"
    fi

    if command -v git &>/dev/null; then
        echo -n "  git ls-remote (via proxy) ... "
        if git -c http.proxy="$HTTP_PROXY" ls-remote https://github.com/git/git.git HEAD &>/dev/null; then
            echo -e "${GREEN}OK${NC}"
        else
            echo -e "${RED}FAILED${NC}"
        fi
    fi
}

# ==================== WSL Proxy Config from Windows ====================

configure_wsl() {
    header "Configuring WSL Proxy from Windows Host"

    # Check if wsl.exe is available
    if ! command -v wsl.exe &>/dev/null; then
        error "wsl.exe not found. Are you on Windows?"
        exit 1
    fi

    # Detect WSL distro
    if [[ -z "$DISTRO" ]]; then
        DISTRO=$(wsl.exe -l -q 2>/dev/null | grep -i "running" -A 1 | tail -1 | tr -d ' \r' || true)
        if [[ -z "$DISTRO" ]]; then
            DISTRO=$(wsl.exe -l -q 2>/dev/null | head -1 | tr -d ' \r' || true)
        fi
        if [[ -z "$DISTRO" ]]; then
            error "No WSL distro detected. Specify with --distro"
            wsl.exe -l -v 2>/dev/null
            exit 1
        fi
    fi
    info "Target WSL distro: $DISTRO"

    # Detect Windows host IP from WSL
    info "Detecting Windows host IP..."
    HOST_IP=$(wsl.exe -d "$DISTRO" -- bash -c "ip route 2>/dev/null | grep '^default' | sed 's/.* via \([0-9.]*\).*/\1/'" 2>/dev/null || true)
    if [[ -z "$HOST_IP" ]]; then
        HOST_IP=$(wsl.exe -d "$DISTRO" -- bash -c "getent hosts host.docker.internal 2>/dev/null | awk '{print \$1}'" 2>/dev/null || true)
    fi
    if [[ -z "$HOST_IP" ]]; then
        HOST_IP="172.25.48.1"
        warn "Could not auto-detect host IP, using default: $HOST_IP"
    else
        info "Detected host IP: $HOST_IP"
    fi

    # Generate proxy config
    local PROXY_CONFIG
    PROXY_CONFIG=$(cat << SHELLEOF

# === WSL Proxy Configuration ===
export HOST_IP=${HOST_IP}
export PROXY_PORT=${PROXY_PORT}

proxy_on() {
    export HTTP_PROXY="http://\${HOST_IP}:\${PROXY_PORT}"
    export HTTPS_PROXY="http://\${HOST_IP}:\${PROXY_PORT}"
    export http_proxy="\${HTTP_PROXY}"
    export https_proxy="\${HTTPS_PROXY}"
    export ALL_PROXY="\${HTTP_PROXY}"
    export all_proxy="\${HTTP_PROXY}"
    export NO_PROXY="localhost,127.0.0.1,::1,*.local,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"
    export no_proxy="\${NO_PROXY}"
    echo "Proxy ON: \${HTTP_PROXY}"
}

proxy_off() {
    unset HTTP_PROXY HTTPS_PROXY http_proxy https_proxy ALL_PROXY all_proxy NO_PROXY no_proxy
    echo "Proxy OFF"
}

proxy_status() {
    if [ -n "\${HTTP_PROXY}" ]; then
        echo "Proxy is ON: \${HTTP_PROXY}"
    else
        echo "Proxy is OFF"
    fi
}

# 默认开启代理（注释下一行可禁用自动开启）
proxy_on
# === End Proxy Configuration ===
SHELLEOF
)

    # Base64 encode to avoid shell expansion issues
    local B64
    B64=$(echo "$PROXY_CONFIG" | base64 -w0 2>/dev/null || echo "$PROXY_CONFIG" | base64 2>/dev/null || true)
    if [[ -z "$B64" ]]; then
        error "base64 encoding failed"
        exit 1
    fi

    # Write to .bashrc in WSL
    header "Writing to ~/.bashrc"
    wsl.exe -d "$DISTRO" -- bash -c "sed -i '/^# === WSL Proxy Configuration ===/,/^# === End Proxy Configuration ===/d' ~/.bashrc 2>/dev/null; echo \"$B64\" | base64 -d >> ~/.bashrc" && info "~/.bashrc updated" || error "~/.bashrc write failed"

    # Write to .zshrc in WSL
    header "Writing to ~/.zshrc"
    wsl.exe -d "$DISTRO" -- bash -c "sed -i '/^# === WSL Proxy Configuration ===/,/^# === End Proxy Configuration ===/d' ~/.zshrc 2>/dev/null; echo \"$B64\" | base64 -d >> ~/.zshrc" && info "~/.zshrc updated" || warn "~/.zshrc write failed (not installed?)"

    # Configure Git proxy in WSL
    header "Configuring Git Proxy in WSL"
    wsl.exe -d "$DISTRO" -- bash -c "git config --global http.proxy http://${HOST_IP}:${PROXY_PORT} && git config --global https.proxy http://${HOST_IP}:${PROXY_PORT}" && info "Git proxy configured in WSL" || error "Git proxy config failed"

    # Verify
    header "Verifying Configuration"
    wsl.exe -d "$DISTRO" -- bash -c "echo '=== Verifying WSL proxy ===' && bash -i -c 'proxy_status' 2>&1" | grep -v "screen size"

    info "WSL proxy configuration complete!"
    echo ""
    echo "  Distro:     $DISTRO"
    echo "  Host IP:    $HOST_IP"
    echo "  Port:       $PROXY_PORT"
    echo "  Proxy URL:  http://${HOST_IP}:${PROXY_PORT}"
    echo ""
    echo "  Commands available in WSL:"
    echo "    proxy_on      - Enable proxy"
    echo "    proxy_off     - Disable proxy"
    echo "    proxy_status  - Check proxy status"
}

# ==================== Auto Fix ====================

auto_fix() {
    header "Auto-Fix: WSL Proxy Issues"
    clean
    switch_to_ssh || true
    test_connection
    info "Auto-fix complete!"
}

# ==================== Main ====================

if [[ -z "$ACTION" ]]; then
    show_usage
fi

case "$ACTION" in
    diagnose)      diagnose ;;
    clean)         clean ;;
    ssh)           switch_to_ssh ;;
    test)          test_connection ;;
    auto)          auto_fix ;;
    configure-wsl) configure_wsl ;;
esac
