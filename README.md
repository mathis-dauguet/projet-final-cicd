# Projet final CI/CD : automatiser la mise en production d'une application Docker

Chaîne CI/CD complète qui valide, publie puis déploie automatiquement une application Node.js conteneurisée.

```
Code modifié → Tests → Image Docker → Registry → Déploiement → Application accessible
```

## Sommaire

- [Application déployée](#application-déployée)
- [Technologies utilisées](#technologies-utilisées)
- [L'application](#lapplication)
- [Lancer le projet en local](#lancer-le-projet-en-local)
- [Fonctionnement de la CI/CD](#fonctionnement-de-la-cicd)
- [Déclencher une publication](#déclencher-une-publication)
- [Retour arrière (rollback)](#retour-arrière-rollback)
- [Gestion des secrets](#gestion-des-secrets)

## Application déployée

| | |
|---|---|
| URL de l'application | **<https://cicd-pp.mathisdauguet.fr>** |
| Image Docker | [`ghcr.io/mathis-dauguet/projet-final-cicd`](https://github.com/mathis-dauguet/projet-final-cicd/pkgs/container/projet-final-cicd) |
| Releases | [github.com/mathis-dauguet/projet-final-cicd/releases](https://github.com/mathis-dauguet/projet-final-cicd/releases) |

```bash
curl https://cicd-pp.mathisdauguet.fr   # → OK
```

## Technologies utilisées

| Rôle | Choix |
|---|---|
| Langage | TypeScript (exécuté sur Node.js 24) |
| Framework | Aucun : module natif `node:http` |
| Bundler | [Rolldown](https://rolldown.rs) (`src/index.ts` → `dist/server.js`) |
| Tests | [Vitest](https://vitest.dev) |
| Conteneurisation | Docker (build multi-étapes sur `node:24-alpine`) |
| Plateforme CI/CD | GitHub Actions |
| Registry | GitHub Container Registry (GHCR) |
| Hébergement | [Coolify](https://coolify.io) (auto-hébergé), piloté par son API depuis GitHub Actions |

## L'application

Un serveur HTTP minimal qui répond `200 OK` à toutes les requêtes. Elle suffit pour vérifier qu'un déploiement a réussi.

```
src/
├── index.ts          # point d'entrée : lit PORT (3000 par défaut) et démarre le serveur
└── server.ts         # le serveur HTTP (exporté pour être testé)
tests/
└── server.test.ts    # démarre le serveur sur un port libre et vérifie la réponse "OK"
.github/
├── workflows/
│   ├── ci.yml        # intégration continue (à chaque push)
│   ├── release.yml   # publication + déploiement (à chaque tag vX.Y.Z)
│   └── deploy.yml    # déploiement Coolify avec retour arrière automatique
└── scripts/
    └── coolify.sh    # appels à l'API Coolify (version en ligne, déploiement)
Dockerfile
```

## Lancer le projet en local

Prérequis : Node.js 24 et npm (ou seulement Docker).

```bash
npm ci                # installer les dépendances
npm run dev           # développement : rebuild + redémarrage automatique
npm test              # lancer les tests Vitest
npm run typecheck     # vérifier les types
npm run build         # produire dist/server.js
npm start             # lancer la version buildée (lit .env si présent)
```

Le port se règle avec la variable `PORT` (voir [.env.example](.env.example)).

Avec Docker :

```bash
docker build -t projet-final-cicd .
docker run --rm -p 3000:3000 projet-final-cicd
curl http://localhost:3000   # → OK
```

Ou directement depuis le registry :

```bash
docker run --rm -p 3000:3000 ghcr.io/mathis-dauguet/projet-final-cicd:latest
```

## Fonctionnement de la CI/CD

Le pipeline repose sur trois workflows GitHub Actions. Chaque job dépend du précédent (`needs`), donc **un échec arrête la suite** : pas d'image si les tests échouent, pas de publication si l'image ne démarre pas, pas de déploiement si la publication échoue.

### 1. Intégration continue ([ci.yml](.github/workflows/ci.yml))

Déclenchée **à chaque push, sur toutes les branches**.

```
Build ──► Tests ──► Image Docker
```

| Job | Rôle |
|---|---|
| **Build** | `npm ci`, vérification des types (`npm run typecheck`), build Rolldown (`npm run build`) |
| **Tests** | `npm test` : exécute les tests Vitest |
| **Image Docker** | `docker build` : vérifie que l'image se construit |

Le résultat est visible dans l'onglet **Actions** du dépôt et sur chaque commit ou pull request.

### 2. Publication et déploiement ([release.yml](.github/workflows/release.yml))

Déclenchée **à la création d'un tag `vX.Y.Z`** (par exemple `v1.0.4`).

```
                                    ┌──► Release GitHub
CI ──► Publication de l'image ──────┤
                                    └──► Déploiement (deploy.yml)
```

| Job | Rôle |
|---|---|
| **CI** | Relance tout le workflow `ci.yml` (build, tests, image) |
| **Publication de l'image** | 1. vérifie que le tag correspond à la version de `package.json`<br>2. construit l'image avec les labels OCI (source, version, commit)<br>3. **smoke test** : lance le conteneur et vérifie qu'il répond en HTTP<br>4. se connecte à GHCR et pousse `:<version>` et `:latest` |
| **Release GitHub** | Crée la release du tag avec les notes générées automatiquement et la commande `docker pull` (rien n'est fait si elle existe déjà) |
| **Déploiement** | Appelle `deploy.yml` avec la version du tag |

Chaque version publiée reste disponible dans le registry sous son propre tag (`ghcr.io/mathis-dauguet/projet-final-cicd:1.0.4`, …). C'est ce qui permet le retour arrière.

### 3. Déploiement ([deploy.yml](.github/workflows/deploy.yml))

Appelé automatiquement par `release.yml`, ou lancé à la main (voir [Retour arrière](#retour-arrière-rollback)). Il tourne dans l'environnement GitHub `production` et un seul déploiement peut s'exécuter à la fois (`concurrency: deploy-production`).

L'application est hébergée sur **Coolify**, configuré pour tirer l'image depuis GHCR. Le workflow ne se connecte pas au serveur : il pilote Coolify par son API via [coolify.sh](.github/scripts/coolify.sh).

| Étape | Rôle |
|---|---|
| **Valider la version** | Vérifie que la version est au format `X.Y.Z` (un `v` en tête est accepté) |
| **Mémoriser la version en production** | Lit dans Coolify la version actuellement déployée : ce sera le point de retour |
| **Déployer** | 1. pointe l'application Coolify sur l'image `:<version>`<br>2. lance le déploiement et attend qu'il se termine (10 min maximum)<br>3. vérifie que l'application répond sur son URL publique |
| **Revenir à la version précédente** | Uniquement **si une étape a échoué** : redéploie automatiquement la version mémorisée |

Le déploiement utilise toujours une **version précise** (`1.0.4`), jamais `latest`. On sait donc toujours exactement ce qui tourne en production, et on peut y revenir.

## Déclencher une publication

La version se gère avec `npm version`, qui modifie `package.json`, crée le commit **et** le tag Git correspondant en une seule commande.

```bash
git checkout main
git pull

npm version patch     # 1.0.4 → 1.0.5 (correctif)
# npm version minor   # 1.0.4 → 1.1.0 (nouvelle fonctionnalité)
# npm version major   # 1.0.4 → 2.0.0 (changement incompatible)

git push --follow-tags
```

Le push du tag `v1.0.5` déclenche le workflow **Release** : tests, publication de l'image, release GitHub puis déploiement. Pour suivre son avancement :

```bash
gh run watch                              # ou onglet "Actions" sur GitHub
gh release view v1.0.5                    # une fois terminé
curl https://cicd-pp.mathisdauguet.fr     # → OK
```

> **Important :** le tag doit correspondre exactement à la version de `package.json` (`v` + version). Sinon le job *Publication de l'image* échoue volontairement : rien n'est publié ni déployé. Il faut donc passer par `npm version` plutôt que de créer le tag à la main.

## Retour arrière (rollback)

Toutes les versions publiées sont conservées dans GHCR. Revenir en arrière consiste à **redéployer l'image d'une version précédente**. On ne reconstruit rien : l'image est exactement celle qui tournait avant.

### Automatique : en cas d'échec du déploiement

Si le déploiement d'une nouvelle version échoue (déploiement Coolify en erreur, délai dépassé ou application qui ne répond pas), le workflow **redéploie automatiquement la version qui était en production**. Le run apparaît en rouge, avec l'avertissement `Échec du déploiement de X, retour à Y`.

### Manuel : revenir à une version précise

Utile quand une version s'est déployée correctement mais pose problème.

1. Retrouver la dernière version saine :

   ```bash
   gh release list
   ```

2. Lancer le workflow **Deploy** avec cette version :

   ```bash
   gh workflow run deploy.yml -f version=1.0.3
   gh run watch
   ```

   Ou depuis GitHub : onglet **Actions** → **Deploy** → **Run workflow**, puis saisir la version (ex. `1.0.3`).

3. Vérifier que l'application répond :

   ```bash
   curl -i https://cicd-pp.mathisdauguet.fr
   ```

4. Corriger le problème sur `main`, puis publier une **nouvelle** version (`npm version patch` + `git push --follow-tags`).

> Ne pas supprimer ni réécrire un tag déjà publié : une version publiée est immuable, et c'est ce qui garantit qu'on peut toujours y revenir.

## Gestion des secrets

- **Aucun identifiant n'est écrit dans le code ni dans les workflows.**
- La connexion à GHCR utilise le `GITHUB_TOKEN` fourni automatiquement par GitHub Actions. Il est passé par variable d'environnement puis `--password-stdin`, pour ne jamais apparaître dans les logs.
- Les accès au déploiement sont stockés dans les **secrets GitHub** (*Settings → Secrets and variables → Actions*, et secrets de l'environnement `production`) :

  | Secret | Contenu |
  |---|---|
  | `COOLIFY_URL` | URL de l'instance Coolify |
  | `COOLIFY_TOKEN` | Jeton d'API Coolify |
  | `COOLIFY_APP_UUID` | Identifiant de l'application dans Coolify |
  | `APP_URL` | URL publique utilisée pour vérifier que l'application répond |

- Les permissions sont minimales et déclarées par job : `contents: read` par défaut, `packages: write` uniquement pour la publication, `contents: write` uniquement pour créer la release.
- En local, la configuration passe par un fichier `.env` ignoré par Git (seul [.env.example](.env.example) est versionné). `.dockerignore` exclut aussi les `.env*` de l'image.
