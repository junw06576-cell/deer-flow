#!/usr/bin/env bash
# Shared helpers for the TFS skill sync entry points.

skill_sync_auth() {
  local pat="${TFS_PAT:-${1:-}}"
  if [[ -z "$pat" ]]; then
    printf 'Set TFS_PAT or pass a TFS PAT as the first argument.\n' >&2
    return 1
  fi
  auth_header="AUTHORIZATION: Basic $(printf ':%s' "$pat" | base64 | tr -d '\n')"
}

gitc() {
  GIT_TERMINAL_PROMPT=0 SKILL_SYNC_AUTH_HEADER="$auth_header" \
    git --config-env=http.extraHeader=SKILL_SYNC_AUTH_HEADER "$@"
}

hot_reload() (
  local base_url="${DEER_FLOW_BASE_URL:-http://127.0.0.1:2026}"
  local cookies csrf response
  if [[ -z "${DEER_FLOW_ADMIN_EMAIL:-}" || -z "${DEER_FLOW_ADMIN_PASSWORD:-}" ]]; then
    printf 'Skill files updated. Set DEER_FLOW_ADMIN_EMAIL and DEER_FLOW_ADMIN_PASSWORD to enable hot reload.\n' >&2
    return 0
  fi

  if ! cookies="$(mktemp)"; then
    printf 'Skill files updated. Could not create a temporary cookie file for hot reload.\n' >&2
    return 0
  fi
  trap 'rm -f -- "$cookies"' EXIT

  if ! curl -fsS --max-time 30 -c "$cookies" -o /dev/null \
    --data-urlencode "username=$DEER_FLOW_ADMIN_EMAIL" \
    --data-urlencode "password=$DEER_FLOW_ADMIN_PASSWORD" \
    "$base_url/api/v1/auth/login/local" || ! grep -q 'access_token' "$cookies"; then
    printf 'Skill files updated. Gateway administrator login failed.\n' >&2
    return 0
  fi

  csrf="$(awk '$6 == "csrf_token" { print $7; exit }' "$cookies")"
  if [[ -n "$csrf" ]] && response="$(curl -fsS --max-time 30 -b "$cookies" \
    -H "X-CSRF-Token: $csrf" -X POST "$base_url/api/skills/reload")" &&
    [[ "$response" =~ \"success\"[[:space:]]*:[[:space:]]*true ]]; then
    printf 'Gateway skill reload complete.\n'
  else
    printf 'Skill files updated. Gateway skill reload failed.\n' >&2
  fi
)

skill_sync_retention() {
  local keep="${BACKUP_KEEP:-3}"
  if [[ ! "$keep" =~ ^[0-9]{1,9}$ ]]; then
    printf 'BACKUP_KEEP must be a non-negative integer of up to nine digits.\n' >&2
    return 1
  fi
  printf '%s\n' "$((10#$keep))"
}

prune_skill_backups() (
  local root="$1" skill="$2" keep="$3" index remaining
  local LC_ALL=C
  shopt -s nullglob
  local backups=("$root/$skill".old.*)
  remaining="${#backups[@]}"
  for ((index = 0; remaining > keep; index++, remaining--)); do
    rm -rf -- "${backups[index]}" || return 1
  done
)
