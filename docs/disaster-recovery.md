# Reprise après sinistre

## Ce qui est sauvegardé, et où

| Élément | Sauvegarde |
|---|---|
| Infra (VPS, nœuds, k3s, NetBird) | ce repo (Terraform) |
| Applications du cluster | argocd_registry, VTT-DD |
| Clés sealed-secrets | `~/sealed-secrets-master-key-<date>.yaml.gpg` + iCloud Drive (`Backups/infra`), passphrase dans le Trousseau et l'app Mots de passe |
| Base VTT prod | Cloudflare R2 : archive barman (`vtt-pg-prod-wal`) + dumps logiques chiffrés |
| State Terraform | S3 `afflair-infra-tfstate-a3acd6` (Paris), versionné 90 jours |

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

1. **Nœuds et k3s** : `./tf.sh apply` (voir [terraform/README.md](../terraform/README.md)).
2. **Clés sealed-secrets, avant tout controller** :
   ```bash
   gpg --decrypt ~/sealed-secrets-master-key-<date>.yaml.gpg \
     | kubectl create --dry-run=client -o json -f - \
     | jq '{apiVersion:"v1",kind:"List",items:[.items[] | del(.metadata.resourceVersion,.metadata.uid,.metadata.creationTimestamp,.metadata.managedFields)]}' \
     | kubectl create -f -
   ```
3. **ArgoCD** (version figée), puis les limites de ressources :
   ```bash
   kubectl create namespace argocd
   kubectl apply --server-side -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.3/manifests/install.yaml
   sed '/^export KUBECONFIG/d' <argocd_registry>/kubernetes/system/argocd/patch-resources.sh | bash
   ```
4. **Accès d'ArgoCD à argocd_registry (privé)** : générer une clé SSH, l'ajouter comme deploy key
   en lecture seule (`gh api repos/theo-mrn/argocd_registry/keys`), puis le secret
   `repo-argocd-registry` (label `argocd.argoproj.io/secret-type=repository`,
   url `git@github.com:theo-mrn/argocd_registry.git`).
5. **Applications, par vagues** (`kubectl apply -f <argocd_registry>/kubernetes/system/argocd/apps/<app>.yml`) :
   1. sealed-secrets, cert-manager, prometheus-crds, cnpg, kyverno
   2. cert-manager-extras, plugin-barman-cloud, crowdsec-secrets, crowdsec
   3. traefik, traefik-extras, cloudflared, kourrier-extras, kourrier
   4. vtt
6. **Base VTT** : `postgres-prod.yaml` (VTT-DD) restaure depuis R2 au démarrage. Avant de
   déployer, faire pointer `externalClusters` sur l'archive **la plus récente** (`serverName`
   actuellement écrit par le plugin) et l'archivage sur un nouveau `serverName`, pour ne jamais
   écrire dans l'archive qui sert à restaurer.

## Le Mac est perdu

- Accès SSH : clé de secours dans l'app Mots de passe (« Clé SSH de secours – cluster »), sur une
  machine avec NetBird connecté au compte.
- À recréer dans le Trousseau : `hostinger-api-token`, `ovh-*`, `netbird-pat`, et une nouvelle
  clé d'accès pour l'utilisateur IAM `terraform-state` (`aws iam create-access-key`, depuis la
  console AWS ou un autre poste) dans `aws-tfstate-access-key` / `aws-tfstate-secret-key`.
- Le state est sur S3 : `./tf.sh init` puis `./tf.sh plan` doit répondre « No changes ».

## Le state Terraform est abîmé

Revenir à une version précédente (gardées 90 jours) avec un compte AWS administrateur :
`aws s3api list-object-versions --bucket afflair-infra-tfstate-a3acd6 --prefix infra/`, puis
recopier la version voulue par-dessus la courante (`aws s3api copy-object … --copy-source
"afflair-infra-tfstate-a3acd6/infra/terraform.tfstate?versionId=<id>"`).

## NetBird est indisponible

Le compte `ubuntu` n'a pas de mot de passe : la console web des hébergeurs ne suffit pas.
Hostinger : réinitialiser le mot de passe root dans hPanel, puis console du navigateur.
OVH : redémarrer en mode rescue depuis l'espace client.
