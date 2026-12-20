#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CERT_DIR="${HOME}/.callsphere-lan-certs"
PORT="8443"
CA_PORT="8081"
LAN_IP=""
SERVE_CA="false"
REBUILD="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --port)
      PORT="$2"
      shift 2
      ;;
    --ip)
      LAN_IP="$2"
      shift 2
      ;;
    --serve-ca)
      SERVE_CA="true"
      shift
      ;;
    --rebuild)
      REBUILD="true"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--ip <LAN_IP>] [--port <8443>] [--serve-ca] [--rebuild]"
      echo ""
      echo "  --ip <IP>     Override auto-detected hotspot/LAN IPv4 address"
      echo "  --port <PORT> HTTPS port to serve CallSphere on (default: 8443)"
      echo "  --serve-ca    Temporarily serve ONLY rootCA.pem on http://<LAN_IP>:8081"
      echo "  --rebuild     Force rebuilding apps/web/dist/ before starting"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

detect_lan_ip() {
  local ip=""
  if command -v ipconfig >/dev/null 2>&1; then
    ip="$(ipconfig getifaddr en0 2>/dev/null || true)"
    if [[ -z "$ip" ]]; then
      ip="$(ipconfig getifaddr en1 2>/dev/null || true)"
    fi
  fi
  if [[ -z "$ip" ]] && command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 addr show scope global 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1 | head -n 1 || true)"
  fi
  if [[ -z "$ip" ]] && command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  if [[ -z "$ip" ]] && command -v ifconfig >/dev/null 2>&1; then
    ip="$(ifconfig 2>/dev/null | awk '/inet / && $2 != "127.0.0.1" {print $2; exit}' || true)"
  fi
  echo "$ip"
}

if [[ -z "$LAN_IP" ]]; then
  LAN_IP="$(detect_lan_ip)"
fi

if [[ -z "$LAN_IP" ]]; then
  echo "ERROR: Could not detect LAN/hotspot IPv4 address." >&2
  echo "Connect this machine to the Poco X6 5G hotspot first, or pass --ip <YOUR_IP>." >&2
  exit 1
fi

if ! command -v mkcert >/dev/null 2>&1; then
  echo "ERROR: mkcert is not installed." >&2
  echo "Install it while you have internet:" >&2
  echo "  macOS: brew install mkcert" >&2
  echo "  Linux: sudo pacman -S mkcert   (or apt install mkcert)" >&2
  exit 1
fi

PYTHON_BIN="${REPO_ROOT}/.venv/bin/python"
if [[ ! -x "$PYTHON_BIN" ]]; then
  echo "ERROR: Python venv not found at ${PYTHON_BIN}." >&2
  echo "Run: python3 -m venv .venv && .venv/bin/pip install -r server/requirements.txt" >&2
  exit 1
fi

mkdir -p "$CERT_DIR"
CERT_FILE="${CERT_DIR}/callsphere-lan.pem"
KEY_FILE="${CERT_DIR}/callsphere-lan-key.pem"
IP_STAMP="${CERT_DIR}/current_ip.txt"

CA_ROOT="$(mkcert -CAROOT)"
ROOT_CA_PEM="${CA_ROOT}/rootCA.pem"
if [[ ! -f "$ROOT_CA_PEM" ]]; then
  echo "Initializing mkcert local Root CA..."
  mkcert -install
fi

PREV_IP=""
if [[ -f "$IP_STAMP" ]]; then
  PREV_IP="$(cat "$IP_STAMP")"
fi

if [[ ! -f "$CERT_FILE" || ! -f "$KEY_FILE" || "$PREV_IP" != "$LAN_IP" ]]; then
  echo "Generating local HTTPS certificate for ${LAN_IP} (previous IP: ${PREV_IP:-none})..."
  mkcert -cert-file "$CERT_FILE" -key-file "$KEY_FILE" "$LAN_IP" localhost 127.0.0.1
  echo "$LAN_IP" > "$IP_STAMP"
else
  echo "Reusing existing HTTPS certificate for ${LAN_IP}."
fi

DIST_DIR="${REPO_ROOT}/apps/web/dist"
if [[ "$REBUILD" == "true" || ! -f "${DIST_DIR}/index.html" ]]; then
  echo "Building frontend bundle (apps/web/dist)..."
  npm --prefix "${REPO_ROOT}/apps/web" run build
fi

CA_PID=""
CA_TMP_DIR=""
cleanup() {
  if [[ -n "$CA_PID" ]]; then
    kill "$CA_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$CA_TMP_DIR" && -d "$CA_TMP_DIR" ]]; then
    rm -rf "$CA_TMP_DIR"
  fi
}
trap cleanup EXIT INT TERM

if [[ "$SERVE_CA" == "true" ]]; then
  CA_TMP_DIR="$(mktemp -d)"
  # Copy ONLY the public Root CA certificate (never rootCA-key.pem)
  cp "$ROOT_CA_PEM" "${CA_TMP_DIR}/rootCA.pem"
  "$PYTHON_BIN" -m http.server "$CA_PORT" --bind 0.0.0.0 --directory "$CA_TMP_DIR" >/dev/null 2>&1 &
  CA_PID=$!
fi

APP_URL="https://${LAN_IP}:${PORT}"
echo ""
echo "============================================================"
echo "  CallSphere Offline LAN Demo"
echo "============================================================"
echo "  Open on phones/laptops : ${APP_URL}"
echo "  Local server URL       : https://localhost:${PORT}"
echo "  ICE mode               : lan (Host-only, no STUN/TURN)"
echo "  Database               : SQLite (server/callsphere_dev.db)"
if [[ "$SERVE_CA" == "true" ]]; then
  echo "  CA cert download       : http://${LAN_IP}:${CA_PORT}/rootCA.pem"
  echo "  (Public rootCA.pem only; stop without --serve-ca for demo)"
fi
echo "============================================================"
echo ""

if command -v qrencode >/dev/null 2>&1; then
  qrencode -t ANSIUTF8 "$APP_URL"
  echo ""
fi

export APP_ENV="development"
export DB_TYPE="sqlite"
export USE_INMEMORY_STORE="true"
export ICE_MODE="lan"
export PORT="$PORT"
export SSL_CERT_FILE="$CERT_FILE"
export SSL_KEY_FILE="$KEY_FILE"
export SERVE_STATIC_DIR="$DIST_DIR"
export CORS_ALLOWED_ORIGINS="https://${LAN_IP}:${PORT},https://localhost:${PORT},https://127.0.0.1:${PORT}"
export PYTHONPATH="${REPO_ROOT}/server"

exec "$PYTHON_BIN" "${REPO_ROOT}/server/run.py"
