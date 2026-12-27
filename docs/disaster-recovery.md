# Reprise après sinistre

## Ce qui est sauvegardé, et où

| Élément | Sauvegarde |
|---|---|
| Infra (VPS, nœuds, k3s, NetBird) | ce repo (Terraform) |
| Applications du cluster | argocd_registry, VTT-DD |
| Clés sealed-secrets | `~/sealed-secrets-master-key-<date>.yaml.gpg` + iCloud Drive (`Backups/infra`), passphrase dans le Trousseau et l'app Mots de passe |
| Base VTT prod | Cloudflare R2 : archive barman (`vtt-pg-prod-wal`) + dumps logiques chiffrés |
| Pocket ID (`auth-pg`) | **aucune, par choix** : tout se recrée (voir plus bas) |
| State Terraform | S3 `theomorin-infra-tfstate-20d7fa` (Paris), versionné 90 jours |

À refaire après toute rotation des clés sealed-secrets (tous les 30 jours) :
`tools/export-sealed-keys.sh`, puis copie du `.gpg` sur iCloud Drive.

## Un nœud est perdu ou à réinstaller

1. Hostinger : réinstaller Ubuntu 26.04 depuis hPanel avec le script post-installation
   `terraform-root-key`. OVH : réinstaller Ubuntu 26.04 avec la clé SSH du Mac.
2. NetBird : supprimer l'ancien pair du nœud dans la console. Sur le Mac, oublier l'ancienne
   clé d'hôte (refusée par `accept-new` une fois changée) : `ssh-keygen -R <nœud>.netbird.cloud`.
3. Rejouer le nœud :
   ```bash
   ./tf.sh apply -replace='module.node["<nœud>"].terraform_data.bootstrap'
   ```
   bootstrap (compte ubuntu) → netbird → system → k3s s'enchaînent.
4. Les volumes `local-path` du nœud sont perdus : les pods qui les portaient sont à recréer.

## Le cluster entier est perdu

1. **Nœuds et k3s** : `./tf.sh apply -target=module.node -target=terraform_data.kubeconfig`
   (les providers Kubernetes et Helm ont besoin du kubeconfig, généré à cette étape).
2. **Clés sealed-secrets, avant ArgoCD** (sinon le controller génère une nouvelle clé) :
   ```bash
   gpg --decrypt ~/sealed-secrets-master-key-<date>.yaml.gpg \
     | kubectl create --dry-run=client -o json -f - \
     | jq -s '{apiVersion:"v1",kind:"List",items:[.[] | (.items // [.])[] | del(.metadata.resourceVersion,.metadata.uid,.metadata.creationTimestamp,.metadata.managedFields)]}' \
     | kubectl create -f -
   ```
3. **Base VTT, avant ArgoCD** : `postgres-prod.yaml` (VTT-DD) restaure depuis R2 au démarrage.
   Commiter d'abord dans VTT-DD : faire pointer `externalClusters` sur l'archive **la plus récente** (`serverName`
   actuellement écrit par le plugin) et l'archivage sur un nouveau `serverName`, pour ne jamais
   écrire dans l'archive qui sert à restaurer.
4. **ArgoCD et tout le reste** : `./tf.sh apply`. Le module `argocd` installe ArgoCD (chart
   Helm), sa deploy key GitHub et l'Application racine, qui déploie les Applications listées
   dans `terraform/main.tf`. Les Applications se raccrochent les unes aux autres par leurs
   retries ; compter une dizaine de minutes.
5. **Pocket ID** repart vide : suivre « Pocket ID est perdu » ci-dessous. Le certificat joker
   est réémis tout seul par Let's Encrypt (jeton Cloudflare scellé, donc restauré avec les clés
   sealed-secrets) ; rien à installer sur les appareils.

## Pocket ID est perdu

Accès de secours pendant ce temps : `kubectl` (par NetBird) ; le compte local d'ArgoCD est
désactivé (`admin.enabled`, `terraform/modules/argocd/values.yaml`).

1. `https://auth.cluster.theomorin.com/setup` : recréer le compte et sa passkey.
2. Recréer le groupe `admins`, y mettre le compte ; marquer l'email vérifié (sinon
   oauth2-proxy refuse la connexion).
3. Recréer les clients OIDC, chacun avec le groupe `admins` dans ses groupes autorisés :
   - `ArgoCD` : callback `https://argocd.cluster.theomorin.com/auth/callback`. Reporter le
     nouveau Client ID dans `terraform/main.tf` (`oidc_client_id`), le secret dans le Trousseau
     (`security add-generic-password -U -s pocket-id-argocd-client-secret -a argocd -w`), puis
     `./tf.sh apply`.
   - `SSO` (oauth2-proxy) : callback `https://sso.cluster.theomorin.com/oauth2/callback`, PKCE
     activé. Resceller `oauth2-proxy/sealed-secret.yml` dans argocd_registry (clés `client-id`,
     `client-secret`, `cookie-secret`).
   - `Wazuh` : callback `https://wazuh.cluster.theomorin.com/auth/openid/login`, sans PKCE. Lancer
     `kubernetes/system/wazuh/seal-sso.sh` dans argocd_registry, puis pousser. D'ici là, le compte
     `admin` de Wazuh fonctionne.

## Le Mac est perdu

- Accès SSH : clé de secours dans l'app Mots de passe (« Clé SSH de secours – cluster »), sur une
  machine avec NetBird connecté au compte.
- À recréer dans le Trousseau : `hostinger-api-token`, `ovh-*`, `netbird-pat`, et une nouvelle
  clé d'accès pour l'utilisateur IAM `terraform-state` (`aws iam create-access-key`, depuis la
  console AWS ou un autre poste) dans `aws-tfstate-access-key` / `aws-tfstate-secret-key`.
  `pocket-id-argocd-client-secret` ne se relit pas dans Pocket ID : en générer un nouveau
  (client `ArgoCD`), le ranger, puis `./tf.sh apply`.
- `cloudflare-dns-theomorin-token` (jeton Cloudflare « Edit zone DNS » de `theomorin.com`) :
  seulement pour resceller `cert-manager/sealed-cloudflare-token.yml` dans argocd_registry ;
  le cluster a déjà le sien.
- Vérifier que `/etc/hosts` ne force aucun nom `*.cluster.theomorin.com`.
- Le state est sur S3 : `./tf.sh init` puis `./tf.sh plan` doit répondre « No changes ».

## Le state Terraform est abîmé

Revenir à une version précédente (gardées 90 jours) avec un compte AWS administrateur :
`aws s3api list-object-versions --bucket theomorin-infra-tfstate-20d7fa --prefix infra/`, puis
recopier la version voulue par-dessus la courante (`aws s3api copy-object … --copy-source
"theomorin-infra-tfstate-20d7fa/infra/terraform.tfstate?versionId=<id>"`).

## NetBird est indisponible

Les outils internes (ArgoCD, Pocket ID…) deviennent injoignables eux aussi. Le compte
`ubuntu` n'a pas de mot de passe : la console web des hébergeurs ne suffit pas.
Hostinger : réinitialiser le mot de passe root dans hPanel, puis console du navigateur.
OVH : redémarrer en mode rescue depuis l'espace client.
