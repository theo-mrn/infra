#!/usr/bin/env bash
# Déploie le veilleur sur Cloudflare. Première fois : `npx wrangler@4.177.0 login`.
#
# Le jeton que Wazuh présente est créé ici et gardé dans le Trousseau macOS ; il est ensuite
# scellé pour le cluster par argocd_registry/kubernetes/system/wazuh/seal-watchdog.sh.
# La clé de chiffrement de Bark est créée ici elle aussi ; elle est à coller dans l'application.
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

if ! kc wazuh-bark-device >/dev/null; then
  read -rsp "Adresse affichée par Bark (https://api.day.app/...) : " address; echo
  device=${address#https://api.day.app/}
  device=${device%%/*}
  [[ $device =~ ^[A-Za-z0-9_-]{8,}$ ]] || { echo "Adresse Bark inattendue" >&2; exit 1; }
  security add-generic-password -a "$USER" -s wazuh-bark-device -w "$device"
fi
if ! kc wazuh-bark-key >/dev/null; then
  security add-generic-password -a "$USER" -s wazuh-bark-key -w "$(openssl rand -hex 16)"
fi

wrangler() { npx --yes wrangler@4.177.0 "$@"; }
wrangler deploy
# Par l'entrée standard : les secrets ne sont ni affichés ni écrits sur le disque.
printf '{"TOKEN":"%s","MAIL_TO":"%s","BARK_DEVICE":"%s","BARK_KEY":"%s"}' \
  "$(kc wazuh-watchdog-token)" "$(kc wazuh-watchdog-mail)" \
  "$(kc wazuh-bark-device)" "$(kc wazuh-bark-key)" |
  wrangler secret bulk

kc wazuh-bark-key | tr -d '\n' | pbcopy
echo "Clé de chiffrement copiée dans le presse-papiers : la coller dans Bark (AES256, GCM, noPadding)."
