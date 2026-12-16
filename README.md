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
- [Déploiement](#déploiement)
- [Retour arrière (rollback)](#retour-arrière-rollback)
- [Gestion des secrets](#gestion-des-secrets)
- [Correspondance avec le sujet](#correspondance-avec-le-sujet)

## Application déployée

| | |
|---|---|
| URL de l'application | **<http://cicd-pp.mathisdauguet.fr>** |
| Image Docker | [`ghcr.io/mathis-dauguet/projet-final-cicd`](https://github.com/mathis-dauguet/projet-final-cicd/pkgs/container/projet-final-cicd) |
| Releases | [github.com/mathis-dauguet/projet-final-cicd/releases](https://github.com/mathis-dauguet/projet-final-cicd/releases) |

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
| Hébergement | **À COMPLÉTER** |

## L'application

Un serveur HTTP minimal qui répond `200 OK` à toutes les requêtes. Elle suffit pour vérifier qu'un déploiement a réussi.

```
src/
├── index.ts      # point d'entrée : lit PORT (3000 par défaut) et démarre le serveur
└── server.ts     # le serveur HTTP (exporté pour être testé)
tests/
└── server.test.ts  # démarre le serveur sur un port libre et vérifie la réponse "OK"
.github/workflows/
├── ci.yml        # intégration continue (à chaque push)
└── release.yml   # publication (à chaque tag vX.Y.Z)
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

Le pipeline est découpé en deux workflows GitHub Actions. Chaque job dépend du précédent (`needs`), donc **un échec arrête la suite** : pas d'image si les tests échouent, pas de publication si l'image ne démarre pas, etc.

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

### 2. Publication ([release.yml](.github/workflows/release.yml))

Déclenchée **à la création d'un tag `vX.Y.Z`** (par exemple `v1.0.1`).

```
CI ──► Publication de l'image ──► Release GitHub ──► Déploiement (à venir)
```

| Job | Rôle |
|---|---|
| **CI** | Relance tout le workflow `ci.yml` (build, tests, image) |
| **Publication de l'image** | 1. vérifie que le tag correspond à la version de `package.json`<br>2. construit l'image avec les labels OCI (source, version, commit)<br>3. **smoke test** : lance le conteneur et vérifie qu'il répond en HTTP<br>4. se connecte à GHCR et pousse `:<version>` et `:latest` |
| **Release GitHub** | Crée la release du tag avec les notes générées automatiquement et la commande `docker pull` |

Chaque version publiée reste disponible dans le registry sous son propre tag (`ghcr.io/mathis-dauguet/projet-final-cicd:1.0.1`, …). C'est ce qui permet le retour arrière.

## Déclencher une publication

La version se gère avec `npm version`, qui modifie `package.json`, crée le commit **et** le tag Git correspondant en une seule commande.

```bash
git checkout main
git pull

npm version patch     # 1.0.1 → 1.0.2 (correctif)
# npm version minor   # 1.0.1 → 1.1.0 (nouvelle fonctionnalité)
# npm version major   # 1.0.1 → 2.0.0 (changement incompatible)

git push --follow-tags
```

Le push du tag `v1.0.2` déclenche le workflow **Release**. Pour suivre son avancement :

```bash
gh run watch                 # ou onglet "Actions" sur GitHub
gh release view v1.0.2       # une fois terminé
```

> **Important :** le tag doit correspondre exactement à la version de `package.json` (`v` + version). Sinon le job *Publication de l'image* échoue volontairement et rien n'est publié. Il faut donc passer par `npm version` plutôt que de créer le tag à la main.

## Déploiement

> **À COMPLÉTER** (issue #4) : plateforme d'hébergement, job de déploiement ajouté à la fin de `release.yml`, secrets utilisés.

Principe retenu : après la publication de l'image, un job `deploy` (environnement GitHub `production`) déploie l'image **versionnée** `ghcr.io/mathis-dauguet/projet-final-cicd:<version>` sur la plateforme distante, puis vérifie que l'application répond à l'URL publique. Si ce contrôle échoue, le job échoue et le workflow passe en rouge.

## Retour arrière (rollback)

Toutes les versions publiées sont conservées dans GHCR. Revenir en arrière consiste à **redéployer l'image d'une version précédente**. On ne reconstruit rien : l'image est exactement celle qui tournait avant.

1. Retrouver la dernière version saine :

   ```bash
   gh release list
   ```

2. Redéployer cette version :

   > **À COMPLÉTER** selon la méthode de déploiement retenue (par exemple relancer le workflow de déploiement avec la version `1.0.1`, ou la commande équivalente sur l'hébergeur).

3. Vérifier que l'application répond :

   ```bash
   curl -i http://cicd-pp.mathisdauguet.fr
   ```

4. Corriger le problème sur `main`, puis publier une **nouvelle** version (`npm version patch` + `git push --follow-tags`).

> Ne pas supprimer ni réécrire un tag déjà publié : une version publiée est immuable, et c'est ce qui garantit qu'on peut toujours y revenir.

## Gestion des secrets

- **Aucun identifiant n'est écrit dans le code ni dans les workflows.**
- La connexion à GHCR utilise le `GITHUB_TOKEN` fourni automatiquement par GitHub Actions. Il est passé par variable d'environnement puis `--password-stdin`, pour ne jamais apparaître dans les logs.
- Les permissions sont minimales et déclarées par job : `contents: read` par défaut, `packages: write` uniquement pour la publication, `contents: write` uniquement pour créer la release.
- Les identifiants de déploiement sont stockés dans les **secrets GitHub** (*Settings → Secrets and variables → Actions*, ou les secrets de l'environnement `production`). **À COMPLÉTER** : liste des secrets.
- En local, la configuration passe par un fichier `.env` ignoré par Git (seul [.env.example](.env.example) est versionné). `.dockerignore` exclut aussi les `.env*` de l'image.
