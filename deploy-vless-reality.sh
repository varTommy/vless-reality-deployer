#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./deploy-vless-reality.sh [options]

Modes:
  1. Local mode  (run directly on the target server)
     ./deploy-vless-reality.sh

  2. Remote mode (run on your local machine and deploy over SSH)
     ./deploy-vless-reality.sh --host <server-ip>

Options:
  --host <ip-or-hostname>       Target server address for SSH deployment.
  --user <ssh-user>             SSH user. Default: root
  --ssh-port <port>             SSH port. Default: 22
  --server-address <address>    Address written into the client node.
                                Default in remote mode: same as --host
                                Default in local mode: auto-detect public IP
  --sni <domain>                REALITY serverName / SNI. Default: www.microsoft.com
  --dest <host:port>            REALITY dest. Default: www.microsoft.com:443
  --client-name <name>          Node name in generated outputs. Default: QJ-Reality
  --output-dir <dir>            Local directory for generated files. Default: ./artifacts
  --skip-qr-assets              Skip local QR code generation.
  --skip-loopback-test          Skip loopback proxy verification.
  --help                        Show this help.

Examples:
  ./deploy-vless-reality.sh
  ./deploy-vless-reality.sh --server-address 64.186.234.20
  ./deploy-vless-reality.sh --host 64.186.234.20
EOF
}

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

shell_quote() {
  printf "%q" "$1"
}

urlencode() {
  local input="$1"
  local output=""
  local i char hex

  for ((i = 0; i < ${#input}; i++)); do
    char="${input:i:1}"
    case "$char" in
      [a-zA-Z0-9.~_-])
        output+="$char"
        ;;
      *)
        printf -v hex '%%%02X' "'$char"
        output+="$hex"
        ;;
    esac
  done

  printf '%s' "$output"
}

generate_qr_with_qrencode() {
  local payload="$1"
  local png_path="$2"
  local svg_path="$3"
  local terminal_path="$4"

  qrencode -o "$png_path" -s 8 -m 2 "$payload"
  qrencode -o "$svg_path" -t SVG "$payload"
  qrencode -o "$terminal_path" -t ANSIUTF8 "$payload"
}

generate_qr_with_python() {
  local payload="$1"
  local png_path="$2"
  local svg_path="$3"
  local dep_dir="$4"

  rm -rf "$dep_dir"
  mkdir -p "$dep_dir"

  python3 -m pip install --disable-pip-version-check --quiet --target "$dep_dir" 'qrcode[pil]' >/dev/null 2>&1

  PYTHONPATH="$dep_dir" python3 - "$payload" "$png_path" "$svg_path" <<'PYTHON_QR'
import sys
import qrcode
import qrcode.image.svg

payload, png_path, svg_path = sys.argv[1], sys.argv[2], sys.argv[3]

png_qr = qrcode.QRCode(border=2, box_size=12)
png_qr.add_data(payload)
png_qr.make(fit=True)
png_img = png_qr.make_image(fill_color="black", back_color="white")
png_img.save(png_path)

svg_factory = qrcode.image.svg.SvgPathImage
svg_qr = qrcode.QRCode(border=2, box_size=12, image_factory=svg_factory)
svg_qr.add_data(payload)
svg_qr.make(fit=True)
svg_img = svg_qr.make_image()
svg_img.save(svg_path)
PYTHON_QR
}

maybe_generate_qr_assets() {
  local label="$1"
  local payload="$2"
  local base_path="$3"
  local terminal_note_path="$4"
  local dep_dir="$5"
  local png_path="${base_path}.png"
  local svg_path="${base_path}.svg"
  local terminal_path="${base_path}.terminal.txt"

  if command -v qrencode >/dev/null 2>&1; then
    generate_qr_with_qrencode "$payload" "$png_path" "$svg_path" "$terminal_path"
    return 0
  fi

  if command -v python3 >/dev/null 2>&1 && python3 -m pip --version >/dev/null 2>&1; then
    if generate_qr_with_python "$payload" "$png_path" "$svg_path" "$dep_dir"; then
      cat >"$terminal_note_path" <<EOF
${label} QR assets generated locally with Python:
- $(basename "$png_path")
- $(basename "$svg_path")
EOF
      return 0
    fi
  fi

  cat >"$terminal_note_path" <<EOF
Unable to generate ${label} QR assets automatically on this machine.
The payload is still available in the corresponding .txt file.

To enable local QR generation next time, install one of:
- qrencode
- python3 + pip
EOF
  return 1
}

emit_deploy_script() {
  cat <<'REMOTE_SCRIPT'
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

apt-get update >/dev/null
apt-get install -y --no-install-recommends curl ca-certificates unzip openssl uuid-runtime >/dev/null

bash -lc "curl -fsSL https://raw.githubusercontent.com/XTLS/Xray-install/main/install-release.sh | bash -s -- install" >/dev/null

XRAY_BIN="/usr/local/bin/xray"
CONFIG_PATH="/usr/local/etc/xray/config.json"
DROPIN_DIR="/etc/systemd/system/xray.service.d"

UUID="$("$XRAY_BIN" uuid)"
X25519_OUTPUT="$("$XRAY_BIN" x25519)"
PRIVATE_KEY="$(printf '%s\n' "$X25519_OUTPUT" | awk -F': ' '/PrivateKey:/ {print $2}')"
PUBLIC_KEY="$(printf '%s\n' "$X25519_OUTPUT" | awk -F': ' '/Password \(PublicKey\):/ {print $2}')"
SHORT_ID="$(openssl rand -hex 8)"
BACKUP_PATH="${CONFIG_PATH}.bak.$(date +%Y%m%d%H%M%S)"

if [[ -f "$CONFIG_PATH" ]]; then
  cp -a "$CONFIG_PATH" "$BACKUP_PATH"
fi

cat >"$CONFIG_PATH" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "$UUID",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "$REALITY_DEST",
          "xver": 0,
          "serverNames": [
            "$REALITY_SERVER_NAME"
          ],
          "privateKey": "$PRIVATE_KEY",
          "maxTimeDiff": 0,
          "shortIds": [
            "$SHORT_ID"
          ]
        }
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    },
    {
      "protocol": "blackhole",
      "tag": "blocked"
    }
  ]
}
EOF

id -u xray >/dev/null 2>&1 || useradd --system --home /var/lib/xray --shell /usr/sbin/nologin --create-home xray
mkdir -p "$DROPIN_DIR"
cat >"${DROPIN_DIR}/20-user.conf" <<'EOF'
[Service]
User=xray
Group=xray
EOF

mkdir -p /var/log/xray
chown -R xray:xray /var/log/xray

"$XRAY_BIN" run -test -config "$CONFIG_PATH" >/dev/null
systemctl daemon-reload
systemctl enable --now xray >/dev/null
systemctl restart xray

printf 'UUID=%s\n' "$UUID"
printf 'PUBLIC_KEY=%s\n' "$PUBLIC_KEY"
printf 'SHORT_ID=%s\n' "$SHORT_ID"
printf 'BACKUP_PATH=%s\n' "$BACKUP_PATH"
printf 'XRAY_VERSION=%s\n' "$("$XRAY_BIN" version | head -n 1)"
REMOTE_SCRIPT
}

emit_loopback_test_script() {
  cat <<'REMOTE_TEST'
set -euo pipefail

TMP_CONFIG="/tmp/xray-client-test.json"
cat >"$TMP_CONFIG" <<EOF
{
  "log": {"loglevel": "warning"},
  "inbounds": [
    {"listen": "127.0.0.1", "port": 10808, "protocol": "socks", "settings": {"udp": false}}
  ],
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "$SERVER_ADDRESS",
            "port": 443,
            "users": [
              {"id": "$UUID", "encryption": "none", "flow": "xtls-rprx-vision"}
            ]
          }
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "fingerprint": "chrome",
          "serverName": "$REALITY_SERVER_NAME",
          "publicKey": "$PUBLIC_KEY",
          "shortId": "$SHORT_ID",
          "spiderX": "/"
        }
      }
    }
  ]
}
EOF

cleanup() {
  if [[ -n "${XRAY_TEST_PID:-}" ]]; then
    kill "$XRAY_TEST_PID" >/dev/null 2>&1 || true
    wait "$XRAY_TEST_PID" >/dev/null 2>&1 || true
  fi
  rm -f "$TMP_CONFIG"
}
trap cleanup EXIT

(/usr/local/bin/xray run -config "$TMP_CONFIG" >/tmp/xray-client-test.log 2>&1) &
XRAY_TEST_PID=$!

for _ in 1 2 3 4 5; do
  sleep 1
  ss -tulpn | grep -q '127.0.0.1:10808' && break
done

curl --max-time 15 --socks5-hostname 127.0.0.1:10808 https://www.cloudflare.com/cdn-cgi/trace | sed -n '1,12p'
REMOTE_TEST
}

parse_deploy_output() {
  local input="$1"

  UUID=""
  PUBLIC_KEY=""
  SHORT_ID=""
  BACKUP_PATH=""
  XRAY_VERSION=""

  while IFS='=' read -r key value; do
    case "$key" in
      UUID) UUID="$value" ;;
      PUBLIC_KEY) PUBLIC_KEY="$value" ;;
      SHORT_ID) SHORT_ID="$value" ;;
      BACKUP_PATH) BACKUP_PATH="$value" ;;
      XRAY_VERSION) XRAY_VERSION="$value" ;;
    esac
  done <<<"$input"

  [[ -n "$UUID" && -n "$PUBLIC_KEY" && -n "$SHORT_ID" ]] || {
    printf '%s\n' "$input" >&2
    die "Failed to parse deployment output"
  }
}

detect_server_address() {
  local detected=""

  if command -v curl >/dev/null 2>&1; then
    detected="$(curl -4fsSL --max-time 8 https://api.ipify.org 2>/dev/null || true)"
  fi

  if [[ -z "$detected" ]] && command -v hostname >/dev/null 2>&1; then
    detected="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi

  [[ -n "$detected" ]] || die "Unable to auto-detect server address. Please pass --server-address explicitly."
  printf '%s' "$detected"
}

verify_local_service() {
  systemctl is-active xray >/dev/null
  ss -tulpn | awk '$5 ~ /:443$/ || $5 ~ /:443[^0-9]/ {found=1} END {exit found ? 0 : 1}'
}

verify_remote_service() {
  ssh -p "$SSH_PORT" "$SSH_TARGET" "systemctl is-active xray >/dev/null && ss -tulpn | awk '\$5 ~ /:443$/ || \$5 ~ /:443[^0-9]/ {found=1} END {exit found ? 0 : 1}'"
}

run_local_deploy() {
  log "Running local deployment on this server"
  REMOTE_OUTPUT="$(
    REALITY_SERVER_NAME="$REALITY_SERVER_NAME" \
    REALITY_DEST="$REALITY_DEST" \
    bash -s -- <<<"$(emit_deploy_script)"
  )"
}

run_remote_deploy() {
  log "Connecting to ${SSH_TARGET}:${SSH_PORT} and deploying Xray REALITY"
  REMOTE_OUTPUT="$(
    ssh -p "$SSH_PORT" -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$SSH_TARGET" \
      "REALITY_SERVER_NAME=$(shell_quote "$REALITY_SERVER_NAME") REALITY_DEST=$(shell_quote "$REALITY_DEST") bash -s --" \
      <<<"$(emit_deploy_script)"
  )"
}

run_local_loopback_test() {
  SERVER_ADDRESS="$1"
  UUID="$2"
  PUBLIC_KEY="$3"
  SHORT_ID="$4"
  REALITY_SERVER_NAME="$5"

  UUID="$UUID" \
  PUBLIC_KEY="$PUBLIC_KEY" \
  SHORT_ID="$SHORT_ID" \
  REALITY_SERVER_NAME="$REALITY_SERVER_NAME" \
  SERVER_ADDRESS="$SERVER_ADDRESS" \
  bash -s -- <<<"$(emit_loopback_test_script)"
}

run_remote_loopback_test() {
  ssh -p "$SSH_PORT" "$SSH_TARGET" \
    "UUID=$(shell_quote "$UUID") PUBLIC_KEY=$(shell_quote "$PUBLIC_KEY") SHORT_ID=$(shell_quote "$SHORT_ID") REALITY_SERVER_NAME=$(shell_quote "$REALITY_SERVER_NAME") SERVER_ADDRESS=$(shell_quote "$SERVER_ADDRESS") bash -s --" \
    <<<"$(emit_loopback_test_script)"
}

render_artifacts() {
  local vless_name vless_url qr_dep_dir

  vless_name="$(urlencode "$CLIENT_NAME")"
  vless_url="vless://${UUID}@${SERVER_ADDRESS}:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${REALITY_SERVER_NAME}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp&headerType=none#${vless_name}"

  cat >"${ARTIFACT_DIR}/mihomo-vless-reality.yaml" <<EOF
proxies:
  - name: "${CLIENT_NAME}"
    type: vless
    server: ${SERVER_ADDRESS}
    port: 443
    udp: true
    uuid: ${UUID}
    flow: xtls-rprx-vision
    tls: true
    servername: ${REALITY_SERVER_NAME}
    client-fingerprint: chrome
    skip-cert-verify: true
    reality-opts:
      public-key: ${PUBLIC_KEY}
      short-id: ${SHORT_ID}
    network: tcp
EOF

  printf '%s\n' "$vless_url" >"${ARTIFACT_DIR}/vless-reality.txt"
  printf '%s\n' "$vless_url" >"${ARTIFACT_DIR}/shadowrocket-vless.txt"
  printf '%s\n' "$vless_url" >"${ARTIFACT_DIR}/mihomo-vless-share.txt"

  cat >"${ARTIFACT_DIR}/deployment-summary.txt" <<EOF
mode=${MODE}
server=${SERVER_ADDRESS}
ssh_target=${SSH_TARGET}
ssh_port=${SSH_PORT}
xray_version=${XRAY_VERSION}
uuid=${UUID}
public_key=${PUBLIC_KEY}
short_id=${SHORT_ID}
sni=${REALITY_SERVER_NAME}
dest=${REALITY_DEST}
backup_path=${BACKUP_PATH}
EOF

  cat >"${ARTIFACT_DIR}/import-guide.txt" <<EOF
Shadowrocket:
- Scan shadowrocket-vless-qr.png or open shadowrocket-vless.txt
- Payload type: vless:// share link

Mihomo / Clash.Meta:
- Preferred import: mihomo-vless-reality.yaml
- Optional QR import for clients that support single-node share links:
  scan mihomo-vless-share-qr.png or open mihomo-vless-share.txt

Notes:
- The Shadowrocket QR and Mihomo share QR contain the same vless:// payload.
- Not every Clash-family client supports QR importing a single vless:// share link.
- YAML import remains the most compatible Mihomo / Clash.Meta method.
EOF

  if [[ "$SKIP_QR_ASSETS" != "1" ]]; then
    log "Generating local QR assets"
    qr_dep_dir="${ARTIFACT_DIR}/.qr-python-deps"

    maybe_generate_qr_assets \
      "Shadowrocket VLESS" \
      "$vless_url" \
      "${ARTIFACT_DIR}/shadowrocket-vless-qr" \
      "${ARTIFACT_DIR}/shadowrocket-vless-qr.note.txt" \
      "$qr_dep_dir"

    maybe_generate_qr_assets \
      "Mihomo share link" \
      "$vless_url" \
      "${ARTIFACT_DIR}/mihomo-vless-share-qr" \
      "${ARTIFACT_DIR}/mihomo-vless-share-qr.note.txt" \
      "$qr_dep_dir"
  fi

  log "Artifacts written to ${ARTIFACT_DIR}"
  printf '\nMihomo file: %s\n' "${ARTIFACT_DIR}/mihomo-vless-reality.yaml"
  printf 'VLESS URL:   %s\n' "$vless_url"
  printf 'Guide:       %s\n' "${ARTIFACT_DIR}/import-guide.txt"
  if [[ "$SKIP_QR_ASSETS" != "1" ]]; then
    printf 'Shadowrocket QR: %s\n' "${ARTIFACT_DIR}/shadowrocket-vless-qr.png"
    printf 'Mihomo QR:       %s\n' "${ARTIFACT_DIR}/mihomo-vless-share-qr.png"
  fi
}

HOST=""
SSH_USER="root"
SSH_PORT="22"
SERVER_ADDRESS=""
REALITY_SERVER_NAME="www.microsoft.com"
REALITY_DEST="www.microsoft.com:443"
CLIENT_NAME="QJ-Reality"
OUTPUT_DIR="./artifacts"
SKIP_QR_ASSETS="0"
SKIP_LOOPBACK_TEST="0"
MODE="local"
SSH_TARGET="local"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --user)
      SSH_USER="${2:-}"
      shift 2
      ;;
    --ssh-port)
      SSH_PORT="${2:-}"
      shift 2
      ;;
    --server-address)
      SERVER_ADDRESS="${2:-}"
      shift 2
      ;;
    --sni)
      REALITY_SERVER_NAME="${2:-}"
      shift 2
      ;;
    --dest)
      REALITY_DEST="${2:-}"
      shift 2
      ;;
    --client-name)
      CLIENT_NAME="${2:-}"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="${2:-}"
      shift 2
      ;;
    --skip-qr-assets)
      SKIP_QR_ASSETS="1"
      shift
      ;;
    --skip-loopback-test)
      SKIP_LOOPBACK_TEST="1"
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1"
      ;;
  esac
done

require_cmd awk
require_cmd sed
require_cmd grep
require_cmd mkdir

if [[ -n "$HOST" ]]; then
  MODE="remote"
  SSH_TARGET="${SSH_USER}@${HOST}"
  require_cmd ssh
  if [[ -z "$SERVER_ADDRESS" ]]; then
    SERVER_ADDRESS="$HOST"
  fi
else
  MODE="local"
  if [[ "$(id -u)" -ne 0 ]]; then
    die "Local mode must be run as root on the target server."
  fi
  if [[ -z "$SERVER_ADDRESS" ]]; then
    SERVER_ADDRESS="$(detect_server_address)"
  fi
fi

SAFE_HOST="$(printf '%s' "$SERVER_ADDRESS" | tr '/:@' '___')"
ARTIFACT_DIR="${OUTPUT_DIR%/}/${SAFE_HOST}"
mkdir -p "$ARTIFACT_DIR"

if [[ "$MODE" == "remote" ]]; then
  run_remote_deploy
else
  run_local_deploy
fi

parse_deploy_output "$REMOTE_OUTPUT"

if [[ "$MODE" == "remote" ]]; then
  log "Verifying xray status and port 443"
  verify_remote_service
else
  log "Verifying xray status and port 443"
  verify_local_service
fi

if [[ "$SKIP_LOOPBACK_TEST" != "1" ]]; then
  log "Running loopback test through the new REALITY node"
  if [[ "$MODE" == "remote" ]]; then
    LOOPBACK_OUTPUT="$(run_remote_loopback_test)"
  else
    LOOPBACK_OUTPUT="$(run_local_loopback_test "$SERVER_ADDRESS" "$UUID" "$PUBLIC_KEY" "$SHORT_ID" "$REALITY_SERVER_NAME")"
  fi
  printf '%s\n' "$LOOPBACK_OUTPUT" >"${ARTIFACT_DIR}/loopback-test.txt"
fi

render_artifacts
