#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETUP_ONLY="false"
REINSTALL="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --setup-only)
      SETUP_ONLY="true"
      shift
      ;;
    --reinstall)
      REINSTALL="true"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--setup-only] [--reinstall]"
      echo ""
      echo "Options:"
      echo "  --setup-only   Install dependencies and prepare .env without starting the server"
      echo "  --reinstall    Force re-running pip install and npm install"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

MISSING_PKGS=()
command -v python3 >/dev/null 2>&1 || MISSING_PKGS+=(python)
command -v node >/dev/null 2>&1 || MISSING_PKGS+=(nodejs)
command -v npm >/dev/null 2>&1 || MISSING_PKGS+=(npm)

if [[ ${#MISSING_PKGS[@]} -gt 0 ]]; then
  if ! command -v pacman >/dev/null 2>&1; then
    echo "ERROR: Missing runtimes (${MISSING_PKGS[*]}) and pacman is not available." >&2
    exit 1
  fi
  echo "==> Installing missing base runtimes via pacman: ${MISSING_PKGS[*]}..."
  sudo pacman -S --needed --noconfirm "${MISSING_PKGS[@]}"
else
  echo "==> Base runtimes already installed (python3, node, npm)."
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
  echo "==> Python dependencies already installed (skipping pip install)."
fi

if [[ "$REINSTALL" == "true" || ! -d "${REPO_ROOT}/apps/web/node_modules" ]]; then
  echo "==> Installing frontend dependencies..."
  npm --prefix "${REPO_ROOT}/apps/web" install
else
  echo "==> Frontend dependencies already installed (skipping npm install)."
fi

if [[ "$SETUP_ONLY" == "true" ]]; then
  echo "==> Setup complete. Run $0 without --setup-only to start CallSphere."
  exit 0
fi

BACKEND_PID=""
DB_UI_PID=""
cleanup() {
  if [[ -n "$DB_UI_PID" ]]; then
    kill "$DB_UI_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$BACKEND_PID" ]]; then
    kill "$BACKEND_PID" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT INT TERM

echo "==> Starting CallSphere backend on http://127.0.0.1:5000 (SQLite + In-Memory)..."
APP_ENV="development" \
DB_TYPE="sqlite" \
USE_INMEMORY_STORE="true" \
PORT="5000" \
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
echo "  CallSphere (Local Dev)"
echo "============================================================"
echo "  App URL                : http://localhost:5173/"
echo "  DB Admin UI            : http://127.0.0.1:${DB_UI_PORT}/"
echo "  Public tunnel command  : cloudflared tunnel --url http://localhost:5173"
echo "  Database               : SQLite (server/callsphere_dev.db)"
echo "============================================================"
echo ""

VITE_API_TARGET="http://127.0.0.1:5000" npm --prefix "${REPO_ROOT}/apps/web" run dev
