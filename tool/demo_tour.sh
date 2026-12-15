#!/usr/bin/env bash
# Runs the recorded demo tour on the connected Android phone, ONE chapter at a time (never in parallel — 8 GB Mac).
#
#   DEMO_EMAIL=… DEMO_PASSWORD=… DEMO_PIN=… tool/demo_tour.sh 1          # one chapter
#   DEMO_EMAIL=… DEMO_PASSWORD=… DEMO_PIN=… tool/demo_tour.sh 3 4 5      # several, in order
#   DEMO_EMAIL=… DEMO_PASSWORD=… DEMO_PIN=… tool/demo_tour.sh all        # the whole tour
#
# Required too: DEMO_DB_NAME — the database name the demo API must be configured with (the script refuses to run otherwise).
# Optional: DEMO_EMPLOYEE_EMAIL (the PIN user's e-mail, default DEMO_EMAIL), DEMO_STORE_ID, API_URL (default: http://<this Mac's LAN IP>:3002),
#           DEVICE (adb serial; default: the first physical Android phone). Credentials are only ever passed as --dart-define; nothing is written.
# Device screenshots (`SHOT <name>` lines from the tour) are saved to docs/branding_screens/ with adb.
# SECRETS: this script never uses `set -x`, never prints a dart-define, and masks DEMO_PASSWORD / DEMO_PIN in everything flutter prints.
set -uo pipefail
set +x
cd "$(dirname "$0")/.."
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"

: "${DEMO_EMAIL:?set DEMO_EMAIL}" "${DEMO_PASSWORD:?set DEMO_PASSWORD}" "${DEMO_PIN:?set DEMO_PIN}" "${DEMO_DB_NAME:?set DEMO_DB_NAME}"
case "$DEMO_PIN" in ''|*[!0-9]*) echo "DEMO_PIN must be digits only"; exit 1 ;; esac
export DEMO_PASSWORD DEMO_PIN

# 0. GUARD: the API must be the demo API (started by solvexo-api/dev/demo-api.sh) configured for the expected database.
#    Only the database NAME is read and printed — never a URI or credentials.
API_DIR="${API_DIR:-$(cd .. && pwd)/solvexo-api}"
MARK="$API_DIR/dev/.run/demo-api.json"; PIDF="$API_DIR/dev/.run/demo-api.pid"
[ -f "$MARK" ] && [ -f "$PIDF" ] || { echo "REFUSING: no demo API is registered. Start it with: DEMO_DB_NAME=$DEMO_DB_NAME $API_DIR/dev/demo-api.sh start"; exit 5; }
API_PID="$(cat "$PIDF")"
kill -0 "$API_PID" 2>/dev/null || { echo "REFUSING: the demo API (pid $API_PID) is not running."; exit 5; }
API_DB="$(sed -nE 's/.*"db":"([^"]*)".*/\1/p' "$MARK")"; API_PORT="$(sed -nE 's/.*"port":([0-9]+).*/\1/p' "$MARK")"
[ "$API_DB" = "$DEMO_DB_NAME" ] || { echo "REFUSING: the API is configured for database '$API_DB', DEMO_DB_NAME is '$DEMO_DB_NAME'."; exit 5; }
[ "$(lsof -nP -iTCP:"$API_PORT" -sTCP:LISTEN -t 2>/dev/null | head -1)" = "$API_PID" ] || { echo "REFUSING: port $API_PORT is not served by the registered demo API process."; exit 5; }
echo "database: $API_DB (matches DEMO_DB_NAME)"
LAN_IP="$(ipconfig getifaddr en0 2>/dev/null || true)"
API_URL="${API_URL:-http://${LAN_IP}:${API_PORT}}"
DEVICE="${DEVICE:-$("$ADB" devices | awk 'NR>1 && $2=="device" && $1 !~ /^emulator/ {print $1; exit}')}"
[ -n "$DEVICE" ] || { echo "No physical Android phone found. Enable USB debugging, plug it in, accept 'Allow USB debugging' on the phone."; exit 2; }
echo "device: $DEVICE   api: $API_URL"

# 1. the API must answer on the LAN, and the PHONE must be able to reach it
curl -fsS -m 5 "$API_URL/health/live" >/dev/null || { echo "The API does not answer at $API_URL (start it: cd ../solvexo-api && node dist/main)"; exit 3; }
HOST="${API_URL#*://}"; HP="${HOST%%/*}"; H="${HP%%:*}"; P="${HP##*:}"
"$ADB" -s "$DEVICE" shell "printf 'GET /health/live HTTP/1.0\r\n\r\n' | toybox nc -w 4 $H $P" | grep -q '"status":"ok"' \
  || { echo "The phone cannot reach $API_URL (same Wi-Fi? macOS firewall?)"; exit 4; }
echo "phone → API: reachable"

chapters=("$@")
[ "${chapters[0]:-}" = "all" ] && chapters=(1 2 3 4 5 6 7 8 9 10 11 12 13 14 15)
[ ${#chapters[@]} -gt 0 ] || { echo "usage: tool/demo_tour.sh <chapter…|all>"; exit 1; }

mkdir -p docs/branding_screens
rc_all=0
for n in "${chapters[@]}"; do
  f="$(printf 'integration_test/demo_tour/ch%02d_*.dart' "$n")"
  file="$(ls $f 2>/dev/null | head -1)"
  [ -n "$file" ] || { echo "no chapter $n"; rc_all=1; continue; }
  echo; echo "════ chapter $n — $file ════"
  flutter test "$file" -d "$DEVICE" \
    --dart-define=API_BASE_URL="$API_URL" --dart-define=APP_ENV=dev \
    --dart-define=DEMO_EMAIL="$DEMO_EMAIL" --dart-define=DEMO_PASSWORD="$DEMO_PASSWORD" --dart-define=DEMO_PIN="$DEMO_PIN" \
    --dart-define=DEMO_EMPLOYEE_EMAIL="${DEMO_EMPLOYEE_EMAIL:-}" --dart-define=DEMO_STORE_ID="${DEMO_STORE_ID:-}" 2>&1 \
  | awk 'BEGIN{pw=ENVIRON["DEMO_PASSWORD"]; pin=ENVIRON["DEMO_PIN"]}
         { l=$0
           if (pw!="") { while ((i=index(l,pw))>0) l=substr(l,1,i-1) "********" substr(l,i+length(pw)) }
           if (pin!="") { out=""; while ((i=index(l,pin))>0) { pre=(i>1)?substr(l,i-1,1):""; post=substr(l,i+length(pin),1);
               if (pre ~ /[0-9]/ || post ~ /[0-9]/) { out=out substr(l,1,i+length(pin)-1) } else { out=out substr(l,1,i-1) "****" }
               l=substr(l,i+length(pin)) } l=out l }
           print l; fflush() }' \
  | while IFS= read -r line; do
      echo "$line"
      case "$line" in
        *"SHOT "*) name="${line##*SHOT }"; name="${name%% *}"; "$ADB" -s "$DEVICE" exec-out screencap -p > "docs/branding_screens/${name}.png" 2>/dev/null ;;
      esac
    done
  rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ] && echo "chapter $n: PASSED" || { echo "chapter $n: FAILED"; rc_all=1; }
done
exit $rc_all
