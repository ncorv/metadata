#!/usr/bin/env bash
# smoke-test.sh ... integration test suite for the metadata server.
# Run from any Ubuntu VM on the same network.
#
# Usage:
#   bash smoke-test.sh [SERVER_IP] [HTTP_PORT]
#
# Defaults:
#   SERVER_IP  = 169.254.169.254
#   HTTP_PORT  = 4000
#
# Dependencies installed automatically: curl, tftp-hpa, python3

set -uo pipefail

SERVER="${1:-169.254.169.254}"
PORT="${2:-4000}"
BASE="http://${SERVER}:${PORT}"
TEST_MAC="52:54:00:$(printf '%02x:%02x:%02x' $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256)))"
PASS=0
FAIL=0
SKIP=0

# ── Colours ───────────────────────────────────────────────────────────────────
GRN='\033[0;32m'; RED='\033[0;31m'; YLW='\033[1;33m'; DIM='\033[2m'; NC='\033[0m'
pass()    { echo -e "${GRN}✓${NC}  $1"; PASS=$((PASS+1)); }
fail()    { echo -e "${RED}✗${NC}  $1"; FAIL=$((FAIL+1)); }
skip()    { echo -e "${DIM}–${NC}  $1 (skipped)"; SKIP=$((SKIP+1)); }
section() { echo -e "\n${YLW}▶ $1${NC}"; }

# ── Dependencies ──────────────────────────────────────────────────────────────
section "Checking dependencies"
for pkg in curl tftp python3; do
  if ! command -v "$pkg" &>/dev/null; then
    echo "  installing $pkg..."
    sudo apt-get install -y -qq "${pkg/tftp/tftp-hpa}" 2>/dev/null || true
  fi
done
if command -v curl &>/dev/null; then pass "curl available"; else fail "curl missing ... aborting"; exit 1; fi
if command -v tftp &>/dev/null; then pass "tftp available"; else skip "tftp missing ... TFTP tests will be skipped"; fi
if command -v python3 &>/dev/null; then pass "python3 available"; else skip "python3 missing ... DHCP tests will be skipped"; fi

# ── Helpers ───────────────────────────────────────────────────────────────────
api() { curl -s -o /dev/null -w "%{http_code}" "$@"; }
body() { curl -s "$@"; }

assert_status() {
  local desc="$1" expected="$2" actual="$3"
  [ "$actual" = "$expected" ] && pass "$desc" || fail "$desc (expected $expected, got $actual)"
}

assert_contains() {
  local desc="$1" needle="$2" haystack="$3"
  echo "$haystack" | grep -q "$needle" && pass "$desc" || fail "$desc (expected to contain: $needle)"
}

# ── 1. Connectivity ───────────────────────────────────────────────────────────
section "Connectivity"
if curl -s --connect-timeout 3 "$BASE" &>/dev/null || \
   curl -s --connect-timeout 3 "$BASE" -o /dev/null; then
  pass "Server reachable at $BASE"
else
  fail "Cannot reach $BASE ... aborting"
  echo -e "\n${RED}Server unreachable. Check that metadata is running and the IP/port are correct.${NC}"
  exit 1
fi

# ── 2. Router / error handling ────────────────────────────────────────────────
section "Router"
assert_status "Unknown route returns 404"           "404" "$(api "$BASE/does/not/exist")"
assert_status "Unknown API route returns 404"       "404" "$(api "$BASE/api/nope")"

# ── 3. Config CRUD ────────────────────────────────────────────────────────────
section "Config CRUD API"

MAC_NORMALIZED=$(python3 -c "print('$TEST_MAC'.replace(':', '').lower())")
MAC_ENCODED=$(python3 -c "import urllib.parse; print(urllib.parse.quote('$TEST_MAC'))")

# Delete any dangler from a previous run before we start
curl -s -X DELETE "$BASE/api/configs/$MAC_NORMALIZED" &>/dev/null || true

PAYLOAD=$(cat <<EOF
{
  "config": {
    "mac": "$TEST_MAC",
    "version": 1,
    "locale": "en_US.UTF-8",
    "timezone": "UTC",
    "updates": "all",
    "packages": ["curl"],
    "identity": {
      "hostname": "smoketest",
      "username": "ubuntu",
      "password": "\$6\$rounds=4096\$fakehash"
    }
  }
}
EOF
)

CREATE_STATUS=$(api -X POST "$BASE/api/configs" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD")
assert_status "POST /api/configs creates config" "201" "$CREATE_STATUS"

GET_STATUS=$(api "$BASE/api/configs/$MAC_ENCODED")
assert_status "GET /api/configs/:mac returns 200" "200" "$GET_STATUS"

GET_BODY=$(body "$BASE/api/configs/$MAC_ENCODED")
assert_contains "GET /api/configs/:mac returns correct hostname" "smoketest" "$GET_BODY"

LIST_BODY=$(body "$BASE/api/configs")
assert_contains "GET /api/configs lists configs" "$MAC_NORMALIZED" "$LIST_BODY"

UPDATE_STATUS=$(api -X PUT "$BASE/api/configs/$MAC_ENCODED" \
  -H "Content-Type: application/json" \
  -d '{"config": {"timezone": "America/New_York"}}')
assert_status "PUT /api/configs/:mac updates config" "200" "$UPDATE_STATUS"

UPDATE_BODY=$(body "$BASE/api/configs/$MAC_ENCODED")
assert_contains "PUT /api/configs/:mac persists change" "America/New_York" "$UPDATE_BODY"

MISSING_STATUS=$(api "$BASE/api/configs/000000000000")
assert_status "GET /api/configs/:mac unknown returns 404" "404" "$MISSING_STATUS"

BAD_STATUS=$(api -X PUT "$BASE/api/configs/000000000000" \
  -H "Content-Type: application/json" \
  -d '{"config": {"timezone": "UTC"}}')
assert_status "PUT /api/configs/:mac unknown returns 404" "404" "$BAD_STATUS"

DELETE_UNKNOWN=$(api -X DELETE "$BASE/api/configs/000000000000")
assert_status "DELETE /api/configs/:mac unknown returns 404" "404" "$DELETE_UNKNOWN"

# ── 4. Cloud-init endpoints ───────────────────────────────────────────────────
section "Cloud-init endpoints"

USER_DATA_STATUS=$(api "$BASE/configs/$MAC_ENCODED/user-data")
assert_status "GET /configs/:mac/user-data returns 200" "200" "$USER_DATA_STATUS"

USER_DATA_BODY=$(body "$BASE/configs/$MAC_ENCODED/user-data")
assert_contains "user-data contains #cloud-config header" "#cloud-config" "$USER_DATA_BODY"
assert_contains "user-data contains hostname"             "smoketest"     "$USER_DATA_BODY"

USER_DATA_CT=$(curl -s -o /dev/null -w "%{content_type}" "$BASE/configs/$MAC_ENCODED/user-data")
assert_contains "user-data content-type is yaml" "yaml" "$USER_DATA_CT"

# MAC without colons should also work
USER_DATA_NORM=$(api "$BASE/configs/$MAC_NORMALIZED/user-data")
assert_status "GET /configs/:mac/user-data works without colons" "200" "$USER_DATA_NORM"

META_STATUS=$(api "$BASE/configs/$MAC_ENCODED/meta-data")
assert_status "GET /configs/:mac/meta-data returns 200" "200" "$META_STATUS"
META_BODY=$(body "$BASE/configs/$MAC_ENCODED/meta-data")
assert_contains "meta-data contains instance-id" "instance-id" "$META_BODY"

VENDOR_STATUS=$(api "$BASE/configs/$MAC_ENCODED/vendor-data")
assert_status "GET /configs/:mac/vendor-data returns 200" "200" "$VENDOR_STATUS"

UNKNOWN_USER_DATA=$(api "$BASE/configs/000000000000/user-data")
assert_status "GET /configs/:mac/user-data unknown MAC returns 404" "404" "$UNKNOWN_USER_DATA"

# ── 5. TFTP ───────────────────────────────────────────────────────────────────
section "TFTP"
if command -v tftp &>/dev/null; then
  TFTP_TMP=$(mktemp -d)

  # Try to fetch autoexec.ipxe (always present in tftp dir)
  if timeout 5 tftp -v "$SERVER" -c get autoexec.ipxe "$TFTP_TMP/autoexec.ipxe" 2>/dev/null; then
    pass "TFTP: autoexec.ipxe downloaded successfully"
    [ -s "$TFTP_TMP/autoexec.ipxe" ] && pass "TFTP: autoexec.ipxe is non-empty" || fail "TFTP: autoexec.ipxe is empty"
  else
    fail "TFTP: failed to download autoexec.ipxe (is TFTP_HOST set and service running?)"
  fi

  # File not found should return an error (tftp-hpa exits 0 even on error, so check file wasn't written)
  timeout 5 tftp -v "$SERVER" -c get this-file-does-not-exist.kpxe "$TFTP_TMP/nope" 2>/dev/null || true
  if [ -s "$TFTP_TMP/nope" ]; then
    fail "TFTP: missing file should have returned an error (got a file instead)"
  else
    pass "TFTP: missing file correctly returns error"
  fi

  rm -rf "$TFTP_TMP"
else
  skip "TFTP tests (tftp client not available)"
fi

# ── 6. DHCP proxy ─────────────────────────────────────────────────────────────
section "DHCP proxy (PXE)"
if command -v python3 &>/dev/null; then
  python3 - "$SERVER" <<'PYEOF'
import socket, struct, random, sys

server = sys.argv[1]

def build_discover(xid):
    pkt  = struct.pack('!BBBB', 1, 1, 6, 0)    # op, htype, hlen, hops
    pkt += struct.pack('!I', xid)                # xid
    pkt += struct.pack('!HH', 0, 0)              # secs, flags
    pkt += b'\x00' * 16                          # ciaddr yiaddr siaddr giaddr
    mac  = bytes([0x52,0x54,0x00,0xDE,0xAD,0x02])
    pkt += mac + b'\x00' * 10                    # chaddr (padded to 16)
    pkt += b'\x00' * 64                          # sname
    pkt += b'\x00' * 128                         # file
    pkt += b'\x63\x82\x53\x63'                   # magic cookie
    pkt += b'\x35\x01\x01'                       # option 53: DISCOVER
    pkt += b'\x3c' + bytes([len(b'PXEClient')]) + b'PXEClient'  # option 60
    pkt += b'\x5d\x02\x00\x00'                   # option 93: x86 BIOS
    pkt += b'\xff'                               # end
    return pkt

xid = random.randint(0, 0xFFFFFFFF)

# Bind to port 68 so we receive the broadcast OFFER the server sends to 255.255.255.255:68
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
sock.settimeout(3)
try:
    sock.bind(('', 68))
except PermissionError:
    print("DHCP proxy: cannot bind port 68 (run as root)")
    sys.exit(2)

try:
    sock.sendto(build_discover(xid), (server, 67))
    while True:
        data, addr = sock.recvfrom(1024)
        if len(data) < 240:
            continue
        op   = data[0]
        rxid = struct.unpack('!I', data[4:8])[0]
        if rxid != xid:
            continue  # not our transaction
        msg_type = None
        i = 240  # fixed header (236) + magic cookie (4)
        while i < len(data):
            if data[i] == 255: break
            if data[i] == 0:   i += 1; continue
            opt, length = data[i], data[i+1]
            val = data[i+2:i+2+length]
            if opt == 53: msg_type = val[0]
            i += 2 + length
        if op == 2 and msg_type in (2, 5):
            print("DHCP proxy: received OFFER/ACK ... PXE proxy is responding")
            sys.exit(0)
        else:
            print(f"DHCP proxy: unexpected response op={op} msg_type={msg_type}")
            sys.exit(1)
except socket.timeout:
    print("DHCP proxy: no response (is TFTP_HOST set in .env? Is port 67 reachable?)")
    sys.exit(2)
finally:
    sock.close()
PYEOF
  DHCP_EXIT=$?
  [ $DHCP_EXIT -eq 0 ] && pass "DHCP proxy responded to PXE DISCOVER" \
  || { [ $DHCP_EXIT -eq 2 ] && skip "DHCP proxy: no response (may be disabled)" \
                              || fail "DHCP proxy: unexpected response"; }
else
  skip "DHCP proxy test (python3 not available)"
fi

# ── 7. Cleanup ────────────────────────────────────────────────────────────────
section "Cleanup"
DEL_STATUS=$(api -X DELETE "$BASE/api/configs/$MAC_ENCODED")
assert_status "DELETE test config" "204" "$DEL_STATUS"

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
echo "────────────────────────────────────"
TOTAL=$((PASS + FAIL + SKIP))
echo -e "  ${GRN}${PASS} passed${NC}  ${RED}${FAIL} failed${NC}  ${DIM}${SKIP} skipped${NC}  (${TOTAL} total)"
echo "────────────────────────────────────"
[ $FAIL -eq 0 ] && echo -e "${GRN}All tests passed.${NC}" || echo -e "${RED}Some tests failed.${NC}"
echo ""
[ $FAIL -eq 0 ]
