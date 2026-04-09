#!/usr/bin/env bash
# generate-netboot.sh, downloads alpine netboot files and builds apkovl
# run as root from deploy:install, safe to re-run

set -euo pipefail

APP=metadata
DEPLOY_DIR=/opt/metadata
TFTP_DIR="${DEPLOY_DIR}/tftp"
# modloop + apkovl in DEPLOY_DIR, not TFTP_DIR... dont want 85mb squashfs in ram
MODLOOP_PATH="${DEPLOY_DIR}/modloop-lts"
APKOVL_PATH="${DEPLOY_DIR}/metadata.apkovl.tar.gz"
ALPINE_VERSION=3.21
ARCH=x86_64
ALPINE_CDN="https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION}/releases/${ARCH}/netboot"
OVERLAY_SRC="/tmp/metadata-install/overlay"
WORK_DIR="$(mktemp -d)"

trap 'rm -rf "$WORK_DIR"' EXIT

echo "==> [netboot] work dir: $WORK_DIR"
echo "==> [netboot] tftp dir: $TFTP_DIR"

mkdir -p "$TFTP_DIR"

# remove stale files
echo "==> [netboot] removing old Alpine files"
rm -f "${TFTP_DIR}/vmlinuz-lts" "${TFTP_DIR}/initramfs-lts" "${MODLOOP_PATH}" "${APKOVL_PATH}"

cd "$WORK_DIR"

# download stock alpine netboot files
echo "==> [netboot] downloading Alpine ${ALPINE_VERSION} netboot (${ARCH})"
wget -q "${ALPINE_CDN}/vmlinuz-lts"   -O vmlinuz-lts
wget -q "${ALPINE_CDN}/initramfs-lts" -O initramfs-lts
wget -q "${ALPINE_CDN}/modloop-lts"   -O modloop-lts

echo "==> [netboot] stock initramfs size: $(wc -c < initramfs-lts) bytes"

# build apkovl tarball
echo "==> [netboot] overlay source: $OVERLAY_SRC"
echo "==> [netboot] overlay exists: $([ -d "$OVERLAY_SRC" ] && echo YES || echo NO)"

if [ -d "$OVERLAY_SRC" ]; then
  ls -laR "$OVERLAY_SRC" 2>&1 || true

  # stage overlay
  OVERLAY_DIR="$WORK_DIR/overlay-root"
  mkdir -p "$OVERLAY_DIR"
  cp -rv "${OVERLAY_SRC}/." "$OVERLAY_DIR/"

  # permissions
  find "$OVERLAY_DIR/etc/local.d" -name "*.start" -exec chmod 755 {} \; 2>/dev/null || true
  [ -f "$OVERLAY_DIR/etc/rc.local" ] && chmod 755 "$OVERLAY_DIR/etc/rc.local" || true
  [ -f "$OVERLAY_DIR/etc/shadow" ]   && chmod 640 "$OVERLAY_DIR/etc/shadow"   || true

  # local service in default runlevel so .start scripts run
  mkdir -p "$OVERLAY_DIR/etc/runlevels/default"
  ln -sfn /etc/init.d/local "$OVERLAY_DIR/etc/runlevels/default/local"

  # empty world file so apkovl loader doesnt try to apk add openssl and fail
  mkdir -p "$OVERLAY_DIR/etc/apk"
  cat > "$OVERLAY_DIR/etc/apk/repositories" <<REPOS
https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION}/main
https://dl-cdn.alpinelinux.org/alpine/v${ALPINE_VERSION}/community
REPOS
  : > "$OVERLAY_DIR/etc/apk/world"

  echo "==> [netboot] overlay-root contents:"
  find "$OVERLAY_DIR" -ls 2>&1 || true

  # pack tarball
  echo "==> [netboot] packing apkovl tarball"
  tar -czf "$WORK_DIR/metadata.apkovl.tar.gz" -C "$OVERLAY_DIR" .

  echo "==> [netboot] apkovl size: $(wc -c < "$WORK_DIR/metadata.apkovl.tar.gz") bytes"

  install -m 644 -o "$APP" -g "$APP" "$WORK_DIR/metadata.apkovl.tar.gz" "$APKOVL_PATH"
  echo "==> [netboot] apkovl installed to $APKOVL_PATH"

else
  echo "==> [netboot] WARNING: no overlay at $OVERLAY_SRC ... no apkovl will be served"
fi

# install to tftp dir
echo "==> [netboot] installing to ${TFTP_DIR}"
install -m 644 -o "$APP" -g "$APP" vmlinuz-lts   "${TFTP_DIR}/vmlinuz-lts"
install -m 644 -o "$APP" -g "$APP" initramfs-lts  "${TFTP_DIR}/initramfs-lts"
install -m 644 -o "$APP" -g "$APP" modloop-lts    "${MODLOOP_PATH}"

echo ""
echo "netboot files ready:"
ls -lh "${TFTP_DIR}/vmlinuz-lts" "${TFTP_DIR}/initramfs-lts" "${MODLOOP_PATH}" "${APKOVL_PATH}" 2>/dev/null || true
