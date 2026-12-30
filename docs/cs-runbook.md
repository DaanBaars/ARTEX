# CycleSoftware grey-box test met Artex — runbook

Hoe je de lokale CycleSoftware-app met deze Artex-opstelling test. Zie ook
`cs-artex-setup-prompt.md` (de opdracht) en de skills `cs-context`, `cs-authz`,
`cs-injection-xss`, `cs-reporting` in `skills/`.

## Vaste gegevens
- Company in Artex: **CycleSoftware (lokaal)** (`company_id = 1`), scope = de lokale
  domeinen + CIDR `192.168.65.254/32` (= `host-gateway`, waar de app op 443 luistert).
- Taakcontainers bereiken de app via `ARTEX_TASK_EXTRA_HOSTS` (in `.env`, runner herstart nodig
  bij wijziging). Huidige hosts: `s01/s02.cyclesoftware.local`, `twsc.local`, `www.twsc.local`,
  `api.twsc.local`, `accounts.twsc.local`, `repvelo.local`, `betalen.twsc.local`, `twsc.nl-local`.
- Testaccount-ID's (alleen voor schrijftests, later): 1, 4743, 8899, 6987, 8939, 87, 5185,
  4807, 4845. Betalingen/integraties schakelen op account-ID, niet op omgeving.
- Token: `~/.artex-token` (operator-JWT uit `localStorage.artex_token`). Verloopt; ververs zo nodig.

```bash
T=$(cat ~/.artex-token); A=(-H "Authorization: Bearer $T"); U=http://localhost:8787
```

## 1. Broncode (ver)maken
```bash
scripts/cs-export-source.sh            # -> ~/artex-cs-source/<boom>/ + <boom>.tgz
```
Deterministisch, sluit secrets/keys/deps/tests/assets uit, redigeert bekende hardcoded secrets,
en draait een secretscan. Controleer dat de scan **"Geen verdachte patronen gevonden"** meldt en
dat elke boom onder 4000 bestanden / 32 MiB blijft voordat je levert. Bomen:
`cs-dealer`, `cs-warehouse`, `cs-backoffice`, `cs-consumer` (app-bomen, elk met Core+Helpers+
Libraries), `cs-bundles-a/-b/-c` (diepe domeinlogica + DB-models), `cs-views` (Plates-views, XSS).

## 2. Taak aanmaken (read-only recon eerst)
Payloads staan in `scripts/cs-tasks/*.json` (company_ids=[1], turbo=false, target_gate aan).
```bash
curl -s "${A[@]}" -H 'Content-Type: application/json' \
  -d @scripts/cs-tasks/01-dealer-recon.json "$U/api/tasks"
# -> { "id": <taskID>, ... }  Noteer de taakID.
```
Target-gate staat aan (company-link); scope-egress komt uit de company-scope. Turbo staat uit,
dus doelgoedkeuringen en tool-approvals wachten op jou in de UI.

## 3. Broncode in de taak leveren
```bash
scripts/cs-seed-task.sh <taskID> cs-dealer cs-bundles-a cs-bundles-b cs-bundles-c
```
Upload de tarballs naar `tasks/<taskID>/` via de workspace-API. De taak-goal instrueert de worker
om ze uit te pakken en de codetools op `./cs-dealer` (+ `./cs-bundles-*`) te draaien. Lever bij
XSS-werk ook `cs-views`. **Tip:** pauzeer de taak in de UI tot na het seeden als je zeker wilt
zijn dat de worker de bron ziet, en hervat daarna.

## 4. Volgen en beoordelen
```bash
curl -s "${A[@]}" "$U/api/tasks/$ID/scope"            # effectieve scope + CIDR
curl -s "${A[@]}" "$U/api/skills/cs-authz/usage"      # is de skill gebruikt?
curl -s "${A[@]}" "$U/api/skill-gaps"                 # meldt Artex ontbrekende kennis?
# egress-audit (welke bestemmingen toegestaan/geweigerd):
sudo sed -n '1,40p' data/egress-audit/$ID/egress.jsonl 2>/dev/null
```
Findings staan in de UI (Findings) met gebonden request/response. Beoordeel elke finding zelf
tegen de code (zie `cs-reporting`): bereikbaar, aanvaller-gestuurd, nieuwe capability — anders is
het een hardening-notitie.

## 5. Read-only grens (nu actief)
De eerste taken doen **alleen lezend/GET** + broncode-analyse. Geen POST/PUT/DELETE, geen login-
brute-force. Voor geauthenticeerd testen: lever een sessie via de browserextensie
(`docs/browser-sessions.md`) in plaats van de agent te laten inloggen (brute-force-limiet raakt je
eigen host-IP). BackOffice (`/app/admin`) vereist externe OAuth + e-mail-allowlist: altijd via de
extensie.

## 6. Schrijftests (pas na expliciete go)
1. Blokkeer eerst uitgaand verkeer van de webserver-container (de app schakelt betalingen/orders
   op account-ID, niet op omgeving):
   ```bash
   docker network disconnect cs-codebase_default cs-codebase-webserver-1   # of per geval
   ```
   (bepaal welke netwerken extern bereik geven; koppel na de test terug met `network connect`).
2. Gebruik uitsluitend een testaccount-ID uit de lijst.
3. Mijd altijd: `/app/cs/job/*`, `giant-tunnel`, `RefactorController`, `/app/admin/netwerk/`,
   deploy, secrets, account-reset; stuur nooit `pay_test_mode_disabled=1`.

## 7. Retest na een fix
Zet de finding-status of start een retest via de UI (de `retester`-agent), of `artex_start_finding_retest`
(MCP). Oorspronkelijk bewijs blijft bewaard.

## Opruimen
```bash
curl -s "${A[@]}" -X DELETE "$U/api/companies/1"      # company + scope weg
# .env terugzetten: herstel .env.bak-artexsetup en 'docker compose up -d artex-runner'
# skills weg: rm -rf skills/cs-context skills/cs-authz skills/cs-injection-xss skills/cs-reporting
```
