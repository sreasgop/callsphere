#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAN_MODE="false"
SETUP_ONLY="false"
REINSTALL="false"
LAN_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lan)
      LAN_MODE="true"
      shift
      ;;
    --setup-only)
      SETUP_ONLY="true"
      shift
      ;;
    --reinstall)
      REINSTALL="true"
      shift
      ;;
    --serve-ca|--rebuild)
      LAN_MODE="true"
      LAN_ARGS+=("$1")
      shift
      ;;
    --ip|--port|--api-port)
      LAN_MODE="true"
      LAN_ARGS+=("$1" "$2")
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--lan] [--setup-only] [--reinstall] [LAN options]"
      echo ""
      echo "Modes:"
      echo "  (default)      Set up and run locally on http://localhost:5173 (single Mac, 2 browsers)"
      echo "  --lan          Also install mkcert/qrencode and run offline HTTPS LAN demo"
      echo "  --setup-only   Install dependencies and prepare .env without starting the server"
      echo "  --reinstall    Force re-running pip install and npm install"
      echo ""
      echo "Pass-through LAN options (imply --lan):"
      echo "  --serve-ca     Temporarily serve public rootCA.pem on http://<LAN_IP>:8081"
      echo "  --ip <IP>      Override auto-detected hotspot/LAN IPv4 address"
      echo "  --port <PORT>  HTTPS port for LAN demo (default: 8443)"
      echo "  --rebuild      Force rebuilding apps/web/dist/"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

ensure_brew_pkg() {
  local cmd_name="$1"
  local brew_pkg="$2"
  if command -v "$cmd_name" >/dev/null 2>&1; then
    return
  fi
  if ! command -v brew >/dev/null 2>&1; then
    echo "ERROR: ${cmd_name} is missing and Homebrew (brew) is not installed." >&2
    echo "Install Homebrew from https://brew.sh/ or install ${brew_pkg} manually." >&2
    exit 1
  fi
  echo "==> Installing ${brew_pkg} via Homebrew..."
  brew install "$brew_pkg"
}

echo "==> Checking base macOS tools..."
ensure_brew_pkg python3 python
ensure_brew_pkg node node
ensure_brew_pkg npm node

if [[ "$LAN_MODE" == "true" ]]; then
  echo "==> Checking LAN HTTPS tools (mkcert, qrencode)..."
  ensure_brew_pkg mkcert mkcert
  ensure_brew_pkg qrencode qrencode

  CA_ROOT="$(mkcert -CAROOT)"
  if [[ ! -f "${CA_ROOT}/rootCA.pem" ]]; then
    echo "==> Initializing local mkcert Root CA..."
    mkcert -install
  fi
fi

if [[ ! -f "${REPO_ROOT}/.env" ]]; then
  echo "==> Creating .env from .env.example..."
  cp "${REPO_ROOT}/.env.example" "${REPO_ROOT}/.env"
fi

if [[ ! -x "${REPO_ROOT}/.venv/bin/python" ]]; then
  echo "==> Creating Python virtual environment (.venv)..."
  python3 -m venv "${REPO_ROOT}/.venv"
fi

PY_BIN="${REPO_ROOT}/.venv/bin/python"
if [[ "$REINSTALL" == "true" ]] || ! "$PY_BIN" -c "import flask, flask_socketio, argon2, jwt, pydantic, dotenv, redis, sqlite_web" >/dev/null 2>&1; then
  echo "==> Installing Python backend dependencies..."
  "${REPO_ROOT}/.venv/bin/pip" install -r "${REPO_ROOT}/server/requirements.txt"
else
  echo "==> Python backend dependencies already installed (skipping pip for offline safety)."
fi

if [[ "$REINSTALL" == "true" || ! -d "${REPO_ROOT}/apps/web/node_modules" ]]; then
  echo "==> Installing frontend dependencies..."
  npm --prefix "${REPO_ROOT}/apps/web" install
else
  echo "==> Frontend dependencies already installed (skipping npm install for offline safety)."
fi

if [[ "$LAN_MODE" == "true" && ! -f "${REPO_ROOT}/apps/web/dist/index.html" ]]; then
  echo "==> Building frontend production bundle..."
  npm --prefix "${REPO_ROOT}/apps/web" run build
fi

if [[ "$SETUP_ONLY" == "true" ]]; then
  echo "==> Setup complete. Run without --setup-only to start CallSphere."
  exit 0
fi

if [[ "$LAN_MODE" == "true" ]]; then
  echo "==> Launching CallSphere in offline HTTPS LAN mode..."
  exec "${REPO_ROOT}/scripts/start_lan_demo.sh" "${LAN_ARGS[@]}"
fi

BACKEND_PID=""
DB_UI_PID=""
cleanup() {
  if [[ -n "$BACKEND_PID" ]]; then
    kill "$BACKEND_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$DB_UI_PID" ]]; then
    kill "$DB_UI_PID" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT INT TERM

echo "==> Starting CallSphere backend on http://127.0.0.1:5000 (SQLite + In-Memory + ICE_MODE=lan)..."
APP_ENV="development" \
DB_TYPE="sqlite" \
USE_INMEMORY_STORE="true" \
ICE_MODE="lan" \
PORT="5000" \
SSL_CERT_FILE="" \
SSL_KEY_FILE="" \
SERVE_STATIC_DIR="" \
PYTHONPATH="${REPO_ROOT}/server" \
"$PY_BIN" "${REPO_ROOT}/server/run.py" &
BACKEND_PID=$!

for _ in $(seq 1 40); do
  if "$PY_BIN" -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/api/v1/health', timeout=1)" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done

DB_FILE="${REPO_ROOT}/server/callsphere_dev.db"
DB_UI_PORT="8080"
if [[ -x "${REPO_ROOT}/.venv/bin/sqlite_web" && -f "$DB_FILE" ]]; then
  "${REPO_ROOT}/.venv/bin/sqlite_web" "$DB_FILE" --host 127.0.0.1 --port "$DB_UI_PORT" --no-browser >/dev/null 2>&1 &
  DB_UI_PID=$!
fi

echo ""
echo "============================================================"
echo "  CallSphere Local Demo (MacBook, 2 Browsers, Offline-Safe)"
echo "============================================================"
echo "  Open in 2 browsers/profiles : http://localhost:5173/"
echo "  DB Admin UI (sqlite-web)    : http://127.0.0.1:${DB_UI_PORT}/"
echo "  Tip                         : Use Chrome + Safari (or 2 normal"
echo "                                Chrome profiles, NOT Incognito)"
echo "  ICE mode                    : lan (Host-only, no internet)"
echo "  Database                    : SQLite (server/callsphere_dev.db)"
echo "============================================================"
echo ""

VITE_API_TARGET="http://127.0.0.1:5000" npm --prefix "${REPO_ROOT}/apps/web" run dev
