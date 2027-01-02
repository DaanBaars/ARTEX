#!/usr/bin/env bash
# Egress-blok voor de CycleSoftware app-container tijdens de ARTEX write-fase.
#
# Doel: voorkom dat de app tijdens muterende tests ECHTE externe calls doet
# (Mollie/PayNL/leverancier/SMS/e-mail), terwijl:
#   - inkomende requests van ARTEX gewoon beantwoord blijven (ESTABLISHED/RELATED),
#   - intra-stack verkeer (mysql/keydb/rabbitmq/manticore) blijft werken.
#
# NIET automatisch uitvoeren. Alleen draaien bij de START van de write-fase,
# met expliciete go, als root op de HOST (sudo). Draait op de DOCKER-USER chain,
# dus raakt alleen container-forwarding, niet de host zelf.
#
# Gebruik:
#   sudo bash cs-egress-block.sh status     # toon huidige regels + container-IP
#   sudo bash cs-egress-block.sh block       # zet egress dicht
#   sudo bash cs-egress-block.sh unblock     # haal het blok weg
#
set -euo pipefail

CONTAINER="cs-codebase-webserver-1"
NET="cs-codebase_default"
CHAIN="DOCKER-USER"
MARK="cs-artex-egress-block"   # comment-tag om onze regels terug te vinden

ip_of() { docker inspect "$CONTAINER" --format "{{(index .NetworkSettings.Networks \"$NET\").IPAddress}}"; }
subnet() { docker network inspect "$NET" --format '{{range .IPAM.Config}}{{.Subnet}}{{end}}'; }

case "${1:-status}" in
  status)
    echo "container=$CONTAINER ip=$(ip_of) subnet=$(subnet)"
    echo "--- actieve $MARK regels in $CHAIN ---"
    iptables -S "$CHAIN" | grep "$MARK" || echo "(geen blok actief)"
    ;;
  block)
    IP="$(ip_of)"; SUB="$(subnet)"
    [ -n "$IP" ] || { echo "geen container-IP gevonden"; exit 1; }
    # -I prepend: laatst-ingevoegde regel staat bovenaan, dus eerst DROP, dan de
    # ACCEPT-uitzonderingen (die komen er dan boven => worden eerst gematcht).
    iptables -I "$CHAIN" -s "$IP" -m comment --comment "$MARK" -j DROP
    iptables -I "$CHAIN" -s "$IP" -d "$SUB"        -m comment --comment "$MARK" -j ACCEPT  # intra-stack (db/redis/mq)
    iptables -I "$CHAIN" -s "$IP" -d 127.0.0.0/8   -m comment --comment "$MARK" -j ACCEPT
    iptables -I "$CHAIN" -s "$IP" -m conntrack --ctstate ESTABLISHED,RELATED -m comment --comment "$MARK" -j ACCEPT
    echo "egress GEBLOKKEERD voor $IP (intra-net $SUB + established blijven toegestaan)"
    ;;
  unblock)
    # verwijder alle regels met onze comment-tag
    while iptables -S "$CHAIN" | grep -q "$MARK"; do
      RULE="$(iptables -S "$CHAIN" | grep "$MARK" | head -1 | sed 's/^-A /-D /')"
      # shellcheck disable=SC2086
      iptables $RULE
    done
    echo "egress-blok verwijderd"
    ;;
  *) echo "gebruik: $0 {status|block|unblock}"; exit 2;;
esac
