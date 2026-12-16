#!/usr/bin/env bash
# Pilote l'application Coolify via son API.
#
#   coolify.sh current          affiche la version déployée (X.Y.Z, sinon rien)
#   coolify.sh deploy <version> déploie la version et attend qu'elle soit en ligne
#
# Variables requises : COOLIFY_URL, COOLIFY_TOKEN, COOLIFY_APP_UUID, APP_URL.
set -euo pipefail

: "${COOLIFY_URL:?}" "${COOLIFY_TOKEN:?}" "${COOLIFY_APP_UUID:?}" "${APP_URL:?}"

# Appelle l'API Coolify : api <méthode> <chemin> [options curl].
# Échoue si la réponse n'est pas un code 2xx avec du JSON (erreur, redirection,
# page HTML…), en affichant le code HTTP, la cible d'une redirection
# et le début de la réponse.
api() {
  local method="$1" path="$2" response status code redirect body
  shift 2
  response="$(curl --silent --show-error -X "$method" \
    "${COOLIFY_URL%/}/api/v1$path" \
    -H "Authorization: Bearer $COOLIFY_TOKEN" \
    -H "Accept: application/json" \
    --write-out '\n%{http_code} %{redirect_url}' "$@")"
  status="${response##*$'\n'}"
  body="${response%$'\n'*}"
  code="${status%% *}"
  redirect="${status#* }"
  if [[ "$code" != 2* ]] || ! jq -e . > /dev/null 2>&1 <<< "$body"; then
    echo "::error::Coolify $method /api/v1$path → HTTP $code${redirect:+ (redirection vers $redirect)} : ${body:0:300}" >&2
    return 1
  fi
  printf '%s\n' "$body"
}

# Affiche la version configurée dans Coolify, qui sert de point de retour.
# N'affiche rien si ce n'est pas une version X.Y.Z (ex. "latest", pas fiable).
current() {
  local tag
  tag="$(api GET "/applications/$COOLIFY_APP_UUID" | jq -r '.docker_registry_image_tag // empty')"
  if [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "$tag"
  fi
}

# Attend la fin d'un déploiement Coolify (toutes les 10 s, 10 min maximum).
# Réussit si le statut passe à "finished", échoue si "failed", "cancelled…" ou délai dépassé.
wait_for_deployment() {
  local deployment="$1" status
  for _ in $(seq 60); do
    status="$(api GET "/deployments/$deployment" | jq -r '.status')"
    echo "Déploiement $deployment : $status" >&2
    case "$status" in
      finished) return 0 ;;
      failed | cancelled*) return 1 ;;
    esac
    sleep 10
  done
  echo "Délai dépassé" >&2
  return 1
}

# Déploie une version : pointe Coolify sur l'image <version>, lance le déploiement,
# attend qu'il se termine, puis vérifie que l'application répond sur APP_URL.
deploy() {
  local version="$1" deployment
  echo "Déploiement de la version $version" >&2

  api PATCH "/applications/$COOLIFY_APP_UUID" \
    -H "Content-Type: application/json" \
    -d "{\"docker_registry_image_tag\":\"$version\"}" > /dev/null

  deployment="$(api POST "/deploy?uuid=$COOLIFY_APP_UUID&force=false" \
    | jq -r '.deployments[0].deployment_uuid // empty')"
  [ -n "$deployment" ] || { echo "Coolify n'a pas lancé de déploiement" >&2; return 1; }

  wait_for_deployment "$deployment"

  curl --fail --silent --show-error --max-time 5 \
    --retry 30 --retry-delay 5 --retry-all-errors \
    "$APP_URL" > /dev/null
}

case "${1:-}" in
  current) current ;;
  deploy) deploy "${2:?version manquante}" ;;
  *) echo "Usage : $0 current | deploy <version>" >&2; exit 2 ;;
esac
