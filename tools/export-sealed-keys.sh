#!/usr/bin/env bash
# Exporte les clés sealed-secrets du cluster (chiffrées par passphrase, comme la
# sauvegarde du 2026-09-09), puis vérifie que la sauvegarde déchiffre bien tous
# les SealedSecrets de VTT. Aucune clé ni valeur n'est écrite en clair sur disque.
set -euo pipefail
export GPG_TTY=$(tty)

OUT=~/sealed-secrets-master-key-$(date +%Y%m%d).yaml.gpg
VTT=~/Developer/VTT-DD/infra/cluster/secrets
[ -e "$OUT" ] && { echo "$OUT existe déjà, rien n'est écrasé." >&2; exit 1; }

# Passphrase lue ici puis passée à gpg par un pipe (fd 3) : pas de pinentry,
# pas de fichier temporaire.
read -rsp "Passphrase : " PASS; echo
read -rsp "Confirmation : " PASS2; echo
[ "$PASS" = "$PASS2" ] || { echo "Les passphrases diffèrent." >&2; exit 1; }
[ -n "$PASS" ] || { echo "Passphrase vide." >&2; exit 1; }
unset PASS2
GPG=(gpg --batch --yes --pinentry-mode loopback --passphrase-fd 3)

echo "== 1/2 Export"
kubectl --context theomorin -n kube-system get secret \
  -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml \
  | "${GPG[@]}" --symmetric --cipher-algo AES256 --output "$OUT" 3< <(printf '%s' "$PASS")
chmod 600 "$OUT"

echo "== 2/2 Vérification à partir du fichier sauvegardé"
# --no-symkey-cache : force la vraie relecture avec la passphrase saisie
KEYS=$("${GPG[@]}" --no-symkey-cache --decrypt --quiet "$OUT" 3< <(printf '%s' "$PASS"))
unset PASS
n=$(printf '%s\n' "$KEYS" | grep -cE 'name: sealed-secrets-key[a-z0-9]+$' || true)

ok=0; ko=0
for f in "$VTT"/prod/*.yaml "$VTT"/staging/*.yaml; do
  if kubeseal --recovery-unseal --recovery-private-key <(printf '%s\n' "$KEYS") \
       < "$f" > /dev/null 2>&1; then
    ok=$((ok + 1))
  else
    ko=$((ko + 1)); echo "ÉCHEC : $f"
  fi
done
unset KEYS

echo
echo "Clés dans la sauvegarde : $n (attendu : 7)"
echo "SealedSecrets VTT déchiffrés : $ok, échecs : $ko (attendu : 80 / 0)"
echo "Fichier : $OUT"
