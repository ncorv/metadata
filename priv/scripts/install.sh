#!/usr/bin/env bash
# install.sh, idempotent first-time setup
# run as root, safe to re-run

set -euo pipefail

APP=metadata
DEPLOY_DIR=/opt/metadata
SERVICE_FILE=/etc/systemd/system/${APP}.service
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SYSTEMD_SRC="${SCRIPT_DIR}/../systemd/${APP}.service"

# system user
echo "==> [1/4] System user"
if id "$APP" &>/dev/null; then
  echo "    User '$APP' already exists ... skipping"
else
  useradd --system --no-create-home --shell /usr/sbin/nologin "$APP"
  echo "    Created system user '$APP'"
fi

# deploy directory
echo "==> [2/4] Deploy directory"
install -d -m 0755 "$DEPLOY_DIR"
# owned by deploy user so rsync works, deploy:app chowns after
if [ -n "${SUDO_USER:-}" ]; then
  chown -R "${SUDO_USER}:${APP}" "$DEPLOY_DIR"
  echo "    $DEPLOY_DIR owned by ${SUDO_USER}:${APP} (recursive)"
else
  chown -R "${APP}:${APP}" "$DEPLOY_DIR"
  echo "    $DEPLOY_DIR is ready"
fi

# stable tftp dir, survives deploys
TFTP_DIR="${DEPLOY_DIR}/tftp"
install -d -m 0755 "$TFTP_DIR"
# match parent ownership for rsync
if [ -n "${SUDO_USER:-}" ]; then
  chown "${SUDO_USER}:${APP}" "$TFTP_DIR"
else
  chown "${APP}:${APP}" "$TFTP_DIR"
fi
echo "    $TFTP_DIR ready"

# env file
echo "==> [3/4] Environment file"
if [ -f "${DEPLOY_DIR}/.env" ]; then
  echo "    ${DEPLOY_DIR}/.env already exists ... skipping"
else
  cat > "${DEPLOY_DIR}/.env" <<'EOF'
# generate with: mix phx.gen.secret
SECRET_KEY_BASE=

# postgres
DATABASE_URL=ecto://metadata:password@localhost/metadata

# http port
PORT=4000

# pool size
POOL_SIZE=10

# pxe / tftp, leave blank to disable
TFTP_HOST=

# dhcp proxy bind interface
# PXE_INTERFACE=0.0.0.0

# stable path, not versioned release dir
TFTP_ROOT=/opt/metadata/tftp
EOF
  chown "${APP}:${APP}" "${DEPLOY_DIR}/.env"
  chmod 640 "${DEPLOY_DIR}/.env"
  echo "    Created ${DEPLOY_DIR}/.env ... fill in values before starting the service"
fi

# systemd
echo "==> [4/4] Systemd service"
if [ ! -f "$SYSTEMD_SRC" ]; then
  echo "    ERROR: service file not found at $SYSTEMD_SRC" >&2
  exit 1
fi
install -m 0644 "$SYSTEMD_SRC" "$SERVICE_FILE"
systemctl daemon-reload
systemctl enable "$APP"
echo "    Installed and enabled ${APP}.service"

# done
echo ""
echo "Install complete."
echo ""
if systemctl is-active --quiet "$APP" 2>/dev/null; then
  echo "The service is running. The deploy job will restart it after the next push."
else
  echo "Next steps:"
  echo "  1. Edit ${DEPLOY_DIR}/.env and fill in all required values"
  echo "  2. Run the CI deploy job (or rsync the release manually)"
  echo "  3. sudo systemctl start ${APP}"
fi
