#!/usr/bin/env bash
# cs-export-source.sh — maak een schone, secret-vrije kopie van de CycleSoftware broncode
# voor analyse door Artex-workers. Deterministisch en herhaalbaar: alleen bestanden die in
# git staan, gesplitst in bomen die elk onder de limieten van de Artex-codetools blijven
# (4000 bestanden, 32 MiB, 512 KiB/bestand). Niets wordt in de broncode zelf gewijzigd.
#
# Gebruik:   scripts/cs-export-source.sh [SRC_REPO] [OUT_DIR]
#   SRC_REPO  pad naar de cs-codebase git-repo   (default: /Github/cs-codebase)
#   OUT_DIR   doelmap voor de kopie              (default: ./data/cs-source)
#
# De OUT_DIR wordt per run volledig opnieuw opgebouwd.
set -euo pipefail

SRC_REPO="${1:-/Github/cs-codebase}"
# Default: door de gebruiker beschreven, durende map buiten de git-repo. Artex' eigen
# data/ is root-eigendom; de levering naar een worker is een aparte stap (zie runbook).
OUT_DIR="${2:-$HOME/artex-cs-source}"

if [[ ! -d "$SRC_REPO/.git" ]]; then
  echo "FOUT: $SRC_REPO is geen git-repo" >&2; exit 1
fi

# --- 1. Hard uitgesloten paden (secrets, keys, certs, deps, build, tests) -----------------
# Als een extended-regex over het git-relatieve pad. Bestanden die matchen gaan NOOIT mee.
# Secrets/keys/deps/build/tests, EN binaire/asset-bestanden (de codetools lezen alleen
# broncode; assets blazen alleen de MiB op).
EXCLUDE_RE='(^|/)(\.env|\.env\..*)$|(^|/)data/cache/secrets|(^|/)data/keys/|(^|/)data/certs/|(^|/)vendor/|(^|/)node_modules/|(^|/)tests/|(^|/)\.git/|(^|/)coverage/|(^|/)public/js/|(^|/)resources/locales/|\.(lock|map|png|jpe?g|gif|svg|ico|webp|bmp|pdf|xlsx?|docx?|pptx?|zip|gz|tgz|rar|7z|woff2?|ttf|eot|otf|mp[34]|mov|avi|wav|bin|exe|phar|sql|csv|tsv|po|mo|pot)$'

# --- 2. Bekende secrets in versiebeheerde broncode: in de KOPIE redigeren --------------- #
# Formaat: "pad::sed-expressie". De sed-expressie vervangt de secret-waarde door een
# placeholder maar houdt het bestand geldig PHP. Alleen op de kopie, nooit op het origineel.
declare -a REDACT=(
  "src/Bundles/IntegrationsBundle/Mollie/Clients/ClientCredentials.php"
  "src/Bundles/SupportBundle/ValueObjects/SupportTicket.php"
  "src/Core/ServerConfig.php"
  "src/Core/ServerConfig.php"
)

# --- 3. Boomdefinities: naam -> lijst van git-paden ---------------------------------------
FOUND="src/Core src/Helpers src/Libraries"   # framework-fundament, in elke app-boom
declare -A TREES=(
  [cs-dealer]="$FOUND src/DealerApplication"
  [cs-warehouse]="$FOUND src/WarehouseApplication"
  [cs-backoffice]="$FOUND src/BackOfficeApplication"
  [cs-consumer]="$FOUND src/ConsumerPortalApplication src/ConsumerPaymentApplication src/HandheldApplication src/QRScannerApplication src/SupplierPortalApplication"
  [cs-views]="src/Helpers resources/views resources/js"
)

echo "Bron: $SRC_REPO"
echo "Doel: $OUT_DIR"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

cd "$SRC_REPO"

# copy_paths <doelmap> <git-paden...>
copy_paths() {
  local dest="$1"; shift
  mkdir -p "$dest"
  local p
  for p in "$@"; do
    git ls-files -z -- "$p" \
      | grep -zEv "$EXCLUDE_RE" \
      | while IFS= read -r -d '' f; do
          mkdir -p "$dest/$(dirname "$f")"
          cp "$f" "$dest/$f"
        done
  done
}

# --- 4. Per-app en views-bomen -----------------------------------------------------------
for name in "${!TREES[@]}"; do
  echo "  boom $name ..."
  copy_paths "$OUT_DIR/$name" ${TREES[$name]}
done

# --- 5. Bundles in twee gebalanceerde helften (op cumulatief bestandsaantal) --------------
mapfile -t BUNDLES < <(git ls-files 'src/Bundles/*' | awk -F/ '{print $1"/"$2"/"$3}' | sort -u)
# Greedy balanceren: grootste bundles eerst, elke bundle naar de kleinste pile.
declare -A BCOUNT
for bd in "${BUNDLES[@]}"; do
  BCOUNT[$bd]=$(git ls-files -- "$bd" | grep -Ev "$EXCLUDE_RE" | wc -l)
done
# Adaptieve bin-packing: zoveel bundles-bomen als nodig, elk ruim onder de caps.
# MAXF = max bestanden per bundles-boom (excl. het fundament dat erbij komt).
MAXF=2600
mapfile -t BY_SIZE < <(for bd in "${BUNDLES[@]}"; do echo "${BCOUNT[$bd]} $bd"; done | sort -rn | awk '{print $2}')
declare -a BIN_FILES   # index -> count
declare -a BIN_LIST    # index -> space-separated bundle paths
nbins=0
for bd in "${BY_SIZE[@]}"; do
  placed=0
  for (( i=0; i<nbins; i++ )); do
    if (( BIN_FILES[i] + BCOUNT[$bd] <= MAXF )); then
      BIN_FILES[i]=$(( BIN_FILES[i] + BCOUNT[$bd] )); BIN_LIST[i]="${BIN_LIST[i]} $bd"; placed=1; break
    fi
  done
  if (( ! placed )); then
    BIN_FILES[nbins]=${BCOUNT[$bd]}; BIN_LIST[nbins]="$bd"; nbins=$(( nbins + 1 ))
  fi
done
for (( i=0; i<nbins; i++ )); do
  letter=$(printf "\\$(printf '%03o' $((97+i)))")   # a, b, c ...
  echo "  boom cs-bundles-$letter ..."
  copy_paths "$OUT_DIR/cs-bundles-$letter" $FOUND ${BIN_LIST[i]}
done

# --- 6. Bekende secrets in de kopie redigeren --------------------------------------------
echo "Redigeren van bekende secrets in de kopie ..."
redact_file() {  # <relpath> — alleen op bekende secret-bestanden; agressief (ook comments)
  local rel="$1"
  find "$OUT_DIR" -path "*/$rel" -type f | while read -r cp; do
    # 1) quoted stringwaarde van >=16 tekens -> placeholder, quotes intact
    sed -i -E "s/(['\"])[A-Za-z0-9_\-]{16,}(['\"])/\1__REDACTED__\2/g" "$cp"
    # 2) bare token van >=20 tekens (vangt credentials in // of # comments)
    sed -i -E "s/[A-Za-z0-9_\-]{20,}/__REDACTED__/g" "$cp"
  done
}
for rel in \
  "src/Bundles/IntegrationsBundle/Mollie/Clients/ClientCredentials.php" \
  "src/Bundles/SupportBundle/ValueObjects/SupportTicket.php" \
  "src/Core/ServerConfig.php" \
  "LearningBoxLogin.php" \
  "src/Libraries/GoogleMaps.php" \
  "resources/views/consumer_portal_application/footer_choose_account.php" \
; do
  redact_file "$rel"
done

# --- 7. Secretscan over de kopie ---------------------------------------------------------
echo
echo "=== Secretscan over de kopie ($OUT_DIR) ==="
# Brede, snelle regex-scan. Rapporteert bestand:regel, NOOIT de waarde.
PATS='(?i)(api[_-]?key|secret|passwd|password|token|bearer|private[_-]?key|client[_-]?secret)\s*[=:>]|-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_\-]{20,}|sk_live_[0-9A-Za-z]{10,}|live_[0-9A-Za-z]{20,}'
hits=$(grep -rInaE "$PATS" "$OUT_DIR" 2>/dev/null | grep -vE '__REDACTED__|function |->|\$this|getenv|secret\(' | cut -d: -f1-2 | sort -u || true)
if [[ -n "$hits" ]]; then
  echo "LET OP — mogelijke secrets (bestand:regel, waarde niet getoond). Controleer vóór ingest:"
  echo "$hits" | sed 's#'"$OUT_DIR"'/##' | sed 's/^/  /'
else
  echo "Geen verdachte patronen gevonden."
fi

# --- 8. Rapport: bestanden en MiB per boom (toont of alles onder de caps blijft) ---------
echo
echo "=== Overzicht per boom (cap: 4000 bestanden, 32 MiB) ==="
for d in "$OUT_DIR"/*/; do
  n=$(find "$d" -type f | wc -l)
  mib=$(du -sm "$d" | awk '{print $1}')
  flag=""
  (( n > 4000 )) && flag=" !!>4000 BESTANDEN"
  (( mib > 32 )) && flag="$flag !!>32MiB"
  printf "  %-16s bestanden=%-6s MiB=%-4s%s\n" "$(basename "$d")" "$n" "$mib" "$flag"
done
echo
echo "Klaar. Lever elke boom aan een worker als werkmap of via ../shared."
