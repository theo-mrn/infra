# terraform

Les 5 VPS du cluster et k3s par-dessus.

| Nœud | Fournisseur | IP | Rôle |
|---|---|---|---|
| master | Hostinger (DC 15) | 76.13.44.160 | k3s server |
| worker | Hostinger (DC 15) | 217.65.146.24 | agent |
| worker2 | Hostinger (DC 25, Düsseldorf) | 179.198.197.71 | agent |
| sgp1 | OVH Singapour | 51.79.145.2 | agent, taint `infra.afflair.app/region=ap-sg:NoSchedule` |
| sgp2 | OVH Singapour | 139.99.46.214 | agent, même taint |

## Utilisation

Toujours `./tf.sh` (terraform + identifiants du Trousseau macOS) :

```bash
./tf.sh plan
./tf.sh apply
```

Identifiants attendus dans le Trousseau : `hostinger-api-token`, `ovh-application-key`,
`ovh-application-secret`, `ovh-consumer-key`, `netbird-pat`, `aws-tfstate-access-key`,
`aws-tfstate-secret-key`
(`security add-generic-password -a "$USER" -s <nom> -w`).

`terraform.tfvars` (non versionné) : `netbird_admin_user_id = "<ID NetBird de ton compte>"`.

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
  netbird/            groupes, setup key, politique admins → k3s-nodes (SSH et API)
  argocd/             ArgoCD (chart Helm), deploy key argocd_registry, Application racine
  k3s-node/           un nœud : bootstrap (compte ubuntu) → netbird → system (SSH, ufw) → k3s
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
- kubectl : `kubeconfig.yml` (contexte `afflair`, `https://master.netbird.cloud:6443`).
  À fusionner dans `~/.kube/config` après chaque régénération :
  `KUBECONFIG=~/.kube/config:$PWD/kubeconfig.yml kubectl config view --flatten > /tmp/kc && mv /tmp/kc ~/.kube/config`

SSH et l'API k3s ne répondent plus sur les IP publiques. Seuls 80/443 et le port NetBird (51830/udp) y sont ouverts.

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
- State sur S3 (`afflair-infra-tfstate-a3acd6`, Paris), créé par `state/` : versionné (90 jours),
  chiffré, verrou natif. Accès par l'utilisateur IAM `terraform-state`, limité à ce bucket.
  Il contient des secrets (token k3s, setup key NetBird).
