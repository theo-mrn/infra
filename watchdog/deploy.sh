#!/usr/bin/env bash
# Déploie le veilleur sur Cloudflare. Première fois : `npx wrangler@4.177.0 login`.
#
# Le jeton que Wazuh présente est créé ici et gardé dans le Trousseau macOS ; il est ensuite
# scellé pour le cluster par argocd_registry/kubernetes/system/wazuh/seal-watchdog.sh.
# L'adresse qui reçoit les e-mails doit être vérifiée dans Cloudflare (Email Routing).
set -euo pipefail
cd "$(dirname "$0")"
kc() { security find-generic-password -s "$1" -w 2>/dev/null; }

if ! kc wazuh-watchdog-token >/dev/null; then
  security add-generic-password -a "$USER" -s wazuh-watchdog-token -w "$(openssl rand -hex 32)"
fi
if ! kc wazuh-watchdog-mail >/dev/null; then
  read -rp "Adresse e-mail à prévenir : " mail
  security add-generic-password -a "$USER" -s wazuh-watchdog-mail -w "$mail"
fi

wrangler() { npx --yes wrangler@4.177.0 "$@"; }
wrangler deploy
# Par l'entrée standard : les secrets ne sont ni affichés ni écrits sur le disque.
printf '{"TOKEN":"%s","MAIL_TO":"%s"}' "$(kc wazuh-watchdog-token)" "$(kc wazuh-watchdog-mail)" |
  wrangler secret bulk
