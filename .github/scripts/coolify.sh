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
# Échoue sur une réponse 4xx/5xx en affichant le message d'erreur de Coolify.
api() {
  local method="$1" path="$2"
  shift 2
  curl --fail-with-body --silent --show-error -X "$method" \
    "${COOLIFY_URL%/}/api/v1$path" \
    -H "Authorization: Bearer $COOLIFY_TOKEN" "$@"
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
