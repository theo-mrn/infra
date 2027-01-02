# terraform

Les 5 VPS du cluster et k3s par-dessus.

| Nœud | Fournisseur | IP | Rôle |
|---|---|---|---|
| master | Hostinger (DC 15) | 76.13.44.160 | k3s server |
| worker | Hostinger (DC 15) | 217.65.146.24 | agent |
| worker2 | Hostinger (DC 25, Düsseldorf) | 179.198.197.71 | agent |
| sgp1 | OVH Singapour | 51.79.145.2 | agent, taint `infra.theomorin.com/region=ap-sg:NoSchedule` |
| sgp2 | OVH Singapour | 139.99.46.214 | agent, même taint |

## Utilisation

Toujours `./tf.sh` (terraform + identifiants du Trousseau macOS) :

```bash
./tf.sh plan
./tf.sh apply
```

Identifiants attendus dans le Trousseau : `hostinger-api-token`, `ovh-application-key`,
`ovh-application-secret`, `ovh-consumer-key`, `netbird-pat`, `aws-tfstate-access-key`,
`aws-tfstate-secret-key`, `pocket-id-argocd-client-secret` (secret du client OIDC ArgoCD dans
Pocket ID), `wazuh-discord-url` (webhook Discord pour les alertes Gatus sur `gcp-us`),
`cloudflare-dns-theomorin-token` (jeton Cloudflare DNS-01 pour le certificat TLS de Gatus).
(`security add-generic-password -a "$USER" -s <nom> -w`).

`terraform.tfvars` (non versionné) : `netbird_admin_user_id = "<ID NetBird de ton compte>"`,
`gcp_project_id = "<ID du projet GCP>"`, `oci_tenancy_ocid = "<OCID de la tenancy Oracle>"`.

Pour GCP (`gcp-us`) : s'authentifier via `gcloud auth application-default login` (ADC).
Pour Oracle (`oci-paris`) : clé d'API dans `~/.oci/config`, profil `DEFAULT`.

Le provider GitHub utilise le token de la CLI `gh` (`gh auth login`).

`netbird-pat` est le token du service user NetBird `Terraform` : **expire au bout d'un an**,
à renouveler dans la console NetBird (Users → Service Users).

## Structure

```
main.tf               imports, appels des modules, kubeconfig
nodes.tf              inventaire des VPS
cluster.auto.tfvars   membres du cluster
providers.tf · variables.tf · outputs.tf · tf.sh
state/                bucket S3 du state et utilisateur IAM (state local, sans secret)
modules/
  hostinger-vps/      VPS Hostinger : réinstallation, script post-installation
  ovh-vps/            VPS OVH
  netbird/            groupes, setup key, politiques admins → nœuds (SSH, API) et → Services,
                      Network k3s (Services et pods), groupes et clés des pods NetBird,
                      DNS vers CoreDNS
  argocd/             ArgoCD (chart Helm), deploy key argocd_registry, Application racine,
                      UI interne argocd.cluster.theomorin.com, SSO Pocket ID
  netbird-pods/       pods NetBird : relais vers Services et pods (2), exit node VPN perso
  k3s-node/           un nœud : bootstrap (compte ubuntu) → netbird → system (SSH, ufw) → k3s
  gcp-us/             nœud autonome hors-cluster (GCP Always Free us-east1) : NetBird, Gatus (podman), exit node US
  oci-paris/          VM ARM64 (OCI Always Free eu-paris-1) : réseau, NetBird, système ; k3s est installé par main.tf
```

## Ajouter un nœud

Le déclarer dans `nodes.tf`, l'ajouter à `cluster_nodes`, puis `./tf.sh apply`.
Un nœud Hostinger est **réinstallé** (disque effacé) ; un nœud OVH rejoint tel quel.
Ne jamais retirer un nœud de `cluster_nodes`.

## Accès

Par NetBird uniquement (client NetBird connecté sur le poste, compte dans le groupe `admins`) :

- SSH : `ssh <nœud>` (alias générés dans `ssh_config`, inclus depuis `~/.ssh/config` par
  `Include ~/Developer/infra/terraform/ssh_config`), ou `ssh ubuntu@<nœud>.netbird.cloud`.
  Root et mots de passe refusés.
- kubectl : `kubeconfig.yml` (contexte `theomorin`, `https://master.netbird.cloud:6443`).
  À fusionner dans `~/.kube/config` après chaque régénération :
  `KUBECONFIG=~/.kube/config:$PWD/kubeconfig.yml kubectl config view --flatten > /tmp/kc && mv /tmp/kc ~/.kube/config`

- Services du cluster : par leur nom (`<service>.<namespace>.svc.cluster.local`), sur les ports
  de `service_ports` (`main.tf`, ports des conteneurs).
- Outils internes : `https://<app>.cluster.theomorin.com`, connexion Pocket ID
  ([architecture](../docs/architecture.md#accès-interne-et-authentification)).

Rien ne répond sur les IP publiques, sauf le port NetBird (51830/udp).

**Si NetBird est indisponible** : le compte `ubuntu` n'a pas de mot de passe, la console web des
hébergeurs ne suffit pas. Hostinger : réinitialiser le mot de passe root dans hPanel puis console
du navigateur. OVH : redémarrer en mode rescue depuis l'espace client.

## Clés SSH

Un fichier `.pub` par clé autorisée dans `ssh_keys/` (libellé = nom du fichier) : ajouter ou
supprimer un fichier puis `./tf.sh apply` met à jour `authorized_keys` sur tous les nœuds.
Terraform refuse d'appliquer si sa propre clé (`~/.ssh/id_ed25519.pub`) n'y est plus.

- `macbook` : poste principal, utilisée par Terraform
- `secours` : clé de secours, rangée dans l'app Mots de passe (« Clé SSH de secours – cluster »)

## Pièges

- Détruire un `hostinger_vps` / `ovh_vps` **résilie le VPS** : `prevent_destroy` sur chacun.
- Hostinger : le script post-installation reste minimal, leur WAF bloque tout script qui touche à sudoers ou sshd.
- OVH : renseigner `image_id` ou `public_ssh_key` déclenche une réinstallation.
- Les pods NetBird (`netbird-pods`) ont besoin du cluster : sur un cluster neuf, appliquer
  d'abord `-target=module.node -target=terraform_data.kubeconfig`.
- Changer un commentaire hors des blocs `%{ if }` de `system.sh.tftpl` relance le script sur
  tous les nœuds (apt full-upgrade, ufw réinitialisé).
- State sur S3 (`theomorin-infra-tfstate-20d7fa`, Paris), créé par `state/` : versionné (90 jours),
  chiffré, verrou natif. Accès par l'utilisateur IAM `terraform-state`, limité à ce bucket.
  Il contient des secrets (token k3s, setup key NetBird).
