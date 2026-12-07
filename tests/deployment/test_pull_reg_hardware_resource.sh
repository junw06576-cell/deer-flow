#!/usr/bin/env bash
set -euo pipefail

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
repo="$tmp/playbook"
git init -q --initial-branch=main "$repo"
git -C "$repo" config user.name 'Skill sync test'
git -C "$repo" config user.email 'skill-test@example.invalid'
git -C "$repo" config core.autocrlf false

source_dir="$repo/skills/reg-hardware-resource"
mkdir -p -- "$source_dir/assets" "$repo/skills/other"
printf 'first\n' > "$source_dir/SKILL.md"
printf 'old file\n' > "$source_dir/assets/old.txt"
printf 'other skill\n' > "$repo/skills/other/SKILL.md"
commit() {
  git -C "$repo" add -A
  git -C "$repo" commit -qm "$1"
}
commit initial

export GIT_CONFIG_KEY_0="url.$(git -C "$repo" rev-parse --show-toplevel).insteadOf"
export GIT_CONFIG_VALUE_0='http://tfs2018-web.winning.com.cn:8080/tfs/WN_PH-Platform/RegionalHealth/_git/winex-region-playbook'
export GIT_CONFIG_COUNT=1
export DEER_FLOW_ROOT="$tmp/deer-flow"
export BACKUP_ROOT="$DEER_FLOW_ROOT/backups" BACKUP_KEEP=1 TFS_PAT=test-token
unset DEER_FLOW_ADMIN_EMAIL DEER_FLOW_ADMIN_PASSWORD
target="$DEER_FLOW_ROOT/skills/public/reg-hardware-resource"
sync_skill() { bash "$root/scripts/pull-reg-hardware-resource.sh"; }

sync_skill
[[ "$(cat "$target/SKILL.md")" == first && -f "$target/assets/old.txt" ]]
[[ ! -e "$target/.git" && ! -e "$target/../other" ]]

printf 'second\n' > "$source_dir/SKILL.md"
git -C "$repo" rm -q -- skills/reg-hardware-resource/assets/old.txt
commit update
sync_skill
[[ "$(cat "$target/SKILL.md")" == second && ! -e "$target/assets/old.txt" ]]
backups=("$BACKUP_ROOT/reg-hardware-resource".old.*)
[[ "$(cat "${backups[0]}/SKILL.md")" == first ]]

printf 'asset only\n' > "$source_dir/asset.txt"
git -C "$repo" rm -q -- skills/reg-hardware-resource/SKILL.md
commit invalid
if sync_skill; then
  printf 'Expected the invalid package to fail.\n' >&2
  exit 1
fi
[[ "$(cat "$target/SKILL.md")" == second ]]

printf 'third\n' > "$source_dir/SKILL.md"
commit repair
mkdir -p -- "$tmp/bin"
export SKILL_TEST_MV="$(command -v mv)" SKILL_TEST_TARGET="$target"
cat > "$tmp/bin/mv" <<'EOF'
#!/usr/bin/env bash
if [[ "${SKILL_TEST_FAIL_PUBLISH:-}" == 1 && "${*: -1}" == "$SKILL_TEST_TARGET" && "${*: -2:1}" == */.reg-hardware-resource.* ]]; then
  exit 1
fi
exec "$SKILL_TEST_MV" "$@"
EOF
chmod +x -- "$tmp/bin/mv"
if PATH="$tmp/bin:$PATH" SKILL_TEST_FAIL_PUBLISH=1 sync_skill; then
  printf 'Expected the failed publish to leave the previous package in place.\n' >&2
  exit 1
fi
[[ "$(cat "$target/SKILL.md")" == second ]]

cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -eu
[[ "${*: -1}" == */api/v1/auth/login/local || "${*: -1}" == */api/skills/reload ]]
while (($#)); do
  case "$1" in
    -c) printf 'localhost\tFALSE\t/\tFALSE\t0\taccess_token\ttest-session\nlocalhost\tFALSE\t/\tFALSE\t0\tcsrf_token\ttest-csrf\n' > "$2"; exit 0 ;;
    -H) [[ "$2" == 'X-CSRF-Token: test-csrf' ]]; printf '{"success":true}\n'; exit 0 ;;
  esac
  shift
done
exit 1
EOF
chmod +x -- "$tmp/bin/curl"
if ! output="$(PATH="$tmp/bin:$PATH" DEER_FLOW_ADMIN_EMAIL=test@example.invalid DEER_FLOW_ADMIN_PASSWORD=test-password sync_skill)" ||
  [[ "$output" != *'Gateway skill reload complete.'* ]]; then
  printf 'Expected a successful hot reload. Output:\n%s\n' "$output" >&2
  exit 1
fi
[[ "$(cat "$target/SKILL.md")" == third ]]
backups=("$BACKUP_ROOT/reg-hardware-resource".old.*)
[[ "${#backups[@]}" == 1 && "$(cat "${backups[0]}/SKILL.md")" == second ]]
printf 'Hardware skill sync checks passed.\n'
