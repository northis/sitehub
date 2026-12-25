#!/bin/sh
# Renders the Traefik configuration templates with instance-specific values
# from the environment (.env, passed by docker-compose).
#
# Why this exists: Traefik v3 does not expand ${...} placeholders in its
# configuration files, and when a configuration file is present it ignores
# install options from CLI flags and environment variables. So templates are
# rendered into real files at container start: the static one into
# /etc/traefik/traefik.yml, dynamic ones into /etc/traefik/rendered (a
# writable directory the file provider also watches).
set -e

DEST=/etc/traefik/rendered

# Optional Access JWT verification (see .env.example): the websecure
# entrypoint middleware list gets cf-access-verify@file when it is on,
# and stays untouched otherwise.
if [ "${CF_ACCESS_VERIFY_GLOBAL:-false}" = "true" ]; then
  CF_ACCESS_VERIFY_MIDDLEWARE="- cf-access-verify@file"
else
  CF_ACCESS_VERIFY_MIDDLEWARE=""
fi

# Native-app login callback, shared variant (see the README section about
# non-browser clients): the redirect whitelist is a regex alternation of the
# schemes listed in .env. An empty list renders a pattern that never
# matches, so the callback answers 400 instead of redirecting anywhere.
if [ -n "${APP_CALLBACK_REDIRECTS:-}" ]; then
  APP_CALLBACK_REDIRECTS="$(printf '%s' "$APP_CALLBACK_REDIRECTS" \
    | sed -e 's/[[:space:]]\+/|/g' -e 's/^|//' -e 's/|$//')"
else
  APP_CALLBACK_REDIRECTS='(?!)'
fi

sed -e 's|${DOMAIN}|'"$DOMAIN"'|g' \
    -e 's|${LE_EMAIL}|'"$LE_EMAIL"'|g' \
    -e 's|${LE_CA_SERVER}|'"$LE_CA_SERVER"'|g' \
    -e 's|${CF_ACCESS_VERIFY_MIDDLEWARE}|'"$CF_ACCESS_VERIFY_MIDDLEWARE"'|g' \
    /etc/traefik/traefik.yml.tmpl > /etc/traefik/traefik.yml

for tmpl in /etc/traefik/dynamic-templates/*.yml; do
  [ -e "$tmpl" ] || continue
  # app-callback.yml / app-callback-auth.yml are copy templates for one site
  # (scheme literal): a site's copy is placed in traefik/dynamic/ by hand, so
  # they are not rendered from here.
  case "$tmpl" in
    */app-callback.yml|*/app-callback-auth.yml) continue ;;
  esac
  sed -e 's|${APP_CALLBACK_REDIRECTS}|'"$APP_CALLBACK_REDIRECTS"'|g' \
      "$tmpl" > "${DEST}/$(basename "$tmpl")"
done

exec traefik
