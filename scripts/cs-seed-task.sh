#!/usr/bin/env bash
# cs-seed-task.sh — upload broncodebomen in de workspace van een Artex-taak, zodat de
# worker ze als ./<boom> leest. Gebruikt alleen de geauthenticeerde workspace-API
# (juiste rechten, geen sudo, geen herstart).
#
# Gebruik:  scripts/cs-seed-task.sh <taskID> <boom> [<boom> ...]
#   bv.     scripts/cs-seed-task.sh 7 cs-dealer cs-bundles-a cs-bundles-b
#
# Vereist:  ARTEX_URL (default http://localhost:8787), token in ~/.artex-token,
#           tarballs in SRC_DIR (default ~/artex-cs-source), gemaakt door cs-export-source.sh.
set -euo pipefail

ARTEX_URL="${ARTEX_URL:-http://localhost:8787}"
TOKEN_FILE="${ARTEX_TOKEN_FILE:-$HOME/.artex-token}"
SRC_DIR="${CS_SOURCE_DIR:-$HOME/artex-cs-source}"

[[ $# -ge 2 ]] || { echo "Gebruik: $0 <taskID> <boom> [<boom> ...]" >&2; exit 1; }
[[ -f "$TOKEN_FILE" ]] || { echo "FOUT: token niet gevonden in $TOKEN_FILE" >&2; exit 1; }
TASK="$1"; shift
T=$(cat "$TOKEN_FILE")
auth=(-H "Authorization: Bearer $T")

# Zorg dat de taak-workspace bestaat (bestaat al zodra de taak is gestart; anders maken we hem).
curl -s "${auth[@]}" -X POST -H 'Content-Type: application/json' \
  -d "{\"path\":\"tasks/$TASK\"}" "$ARTEX_URL/api/workspace/mkdir" >/dev/null || true

for tree in "$@"; do
  tgz="$SRC_DIR/$tree.tgz"
  [[ -f "$tgz" ]] || { echo "FOUT: $tgz ontbreekt (draai eerst cs-export-source.sh)" >&2; exit 1; }
  echo "  upload $tree.tgz -> tasks/$TASK/"
  resp=$(curl -s "${auth[@]}" -F "file=@$tgz" "$ARTEX_URL/api/workspace/upload?path=tasks/$TASK")
  echo "    $resp"
done

cat <<EOF

Klaar. In de taak-goal of tegen de worker: pak elke boom uit in de werkmap en analyseer, bv.
  for t in $*; do tar xzf "\$t.tgz"; done
De codetools draaien dan op ./<boom> (bv. dir: "cs-dealer"); diepe bundle-sinks op ./cs-bundles-*.
EOF
