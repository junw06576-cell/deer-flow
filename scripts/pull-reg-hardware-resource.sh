#!/usr/bin/env bash
# Deploy the reg-hardware-resource directory from the TFS playbook repository.
set -euo pipefail

source "$(dirname -- "${BASH_SOURCE[0]}")/skill-sync-common.sh"

skill_name=reg-hardware-resource
repo_url="http://tfs2018-web.winning.com.cn:8080/tfs/WN_PH-Platform/RegionalHealth/_git/winex-region-playbook"
source_path="skills/$skill_name"
deer_flow_root="${DEER_FLOW_ROOT:-/opt/deer-flow}"
skills_public="$deer_flow_root/skills/public"
target="$skills_public/$skill_name"
cache="$deer_flow_root/.skill-sync-cache/winex-region-playbook.git"
backup_root="${BACKUP_ROOT:-$deer_flow_root/backups}"
keep="$(skill_sync_retention)"
skill_sync_auth "${1:-}"

case "$(realpath -m -- "$backup_root")/" in
  "$(realpath -m -- "$deer_flow_root/skills")/"*)
    printf 'BACKUP_ROOT must be outside the skills tree.\n' >&2
    exit 1
    ;;
esac
mkdir -p -- "$skills_public" "$backup_root" "$(dirname -- "$cache")"
# Keep backup moves on the same filesystem so they are directory renames.
if [[ "$(stat -c %d -- "$skills_public")" != "$(stat -c %d -- "$backup_root")" ]]; then
  printf 'BACKUP_ROOT must be on the same filesystem as %s.\n' "$skills_public" >&2
  exit 1
fi

# Serialize runs that share this repository cache and deployment path.
exec 9>"$cache.lock"
flock 9
if [[ ! -f "$cache/HEAD" ]]; then
  git init --quiet --bare "$cache"
fi
printf 'Fetching main from winex-region-playbook.\n'
gitc -C "$cache" fetch --depth=1 --no-tags "$repo_url" refs/heads/main
revision="$(git -C "$cache" rev-parse FETCH_HEAD)"

stage="$(mktemp -d "$skills_public/.$skill_name.XXXXXX")"
backup=''
cleanup() {
  local status=$?
  if [[ -n "$backup" && ( -e "$backup" || -L "$backup" ) && ! -e "$target" && ! -L "$target" ]]; then
    if ! mv -T -- "$backup" "$target"; then
      printf 'Could not restore the previous skill. Backup: %s\n' "$backup" >&2
      status=1
    fi
  fi
  rm -rf -- "$stage"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Materialize just the skill subtree, with SKILL.md at its root.
git -C "$cache" archive "$revision:$source_path" | tar -xf - -C "$stage"
if [[ ! -f "$stage/SKILL.md" || -L "$stage/SKILL.md" ]]; then
  printf 'Invalid skill package at %s (%s): missing regular SKILL.md.\n' "$source_path" "$revision" >&2
  exit 1
fi
# mktemp creates a private directory. Match the mode normally used by git clone.
chmod 755 -- "$stage"

if [[ -e "$target" || -L "$target" ]]; then
  backup="$backup_root/$skill_name.old.$(date -u +%Y%m%d_%H%M%S_%N)"
  mv -T -- "$target" "$backup"
fi
mv -T -- "$stage" "$target"
printf 'Published %s at %s (%s).\n' "$skill_name" "$target" "$revision"
hot_reload
prune_skill_backups "$backup_root" "$skill_name" "$keep"
