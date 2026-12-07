#!/usr/bin/env bash
# pull-reg-auto-req-analysis.sh
# 从 TFS 仓库拉取 reg-auto-req-analysis skill 到 DeerFlow 服务器（纯拉取，绝不推送）
#
# 两种模式自动判断：
#   - 目标目录已是 git 仓库（remote 指向 TFS）→ 增量 pull（日常更新走这里）
#   - 目标目录不存在 / 不是 git 仓库 / remote 不对 → 挪走旧目录 + 全量 clone（首次或重置）
#
# 用法：设置 TFS_PAT 后运行，或 bash pull-reg-auto-req-analysis.sh "<PAT>"
set -uo pipefail

SKILL_DIR="/opt/deer-flow/skills/public/reg-auto-req-analysis-offline"
SKILL_NAME="$(basename "$SKILL_DIR")"
SKILLS_PUBLIC="$(dirname "$SKILL_DIR")"
# 备份目录必须放在 skills/public 之外：
#   DeerFlow 扫描 skills/public 时只排除「点开头」目录（local_skill_storage.py:83），
#   而 `${SKILL_DIR}.old.<ts>` 不以点开头 ⇒ 会被当正式 skill 收录，
#   且字符串排序在正式目录之后 ⇒ 按 name 去重时【归档版覆盖正式版】（必现劫持）。
BACKUP_ROOT="${BACKUP_ROOT:-/opt/deer-flow/backups}"
REPO_URL="http://tfs2018-web.winning.com.cn:8080/tfs/WinCode/Skill/_git/reg-auto-req-analysis-offline"

source "$(dirname -- "${BASH_SOURCE[0]}")/skill-sync-common.sh"
skill_sync_auth "${1:-}" || exit 1
KEEP="$(skill_sync_retention)" || exit 1

# ---- 清理 skills/public 下的历史备份残留（会劫持同名正式 skill），两种模式都执行 ----
stale="$(ls -d "${SKILLS_PUBLIC}/${SKILL_NAME}".old.* 2>/dev/null || true)"
if [ -n "$stale" ]; then
  echo "===== [0/5] 清理 skills/public 下的历史备份残留 ====="
  echo "$stale" | while read -r d; do
    echo "  - 删除: $d"
    rm -rf "$d"
  done
  echo "  ✔ 残留已清（后续备份改放 ${BACKUP_ROOT}）"
fi

echo "===== [1/5] 探测远程仓库 ====="
if ! gitc ls-remote "$REPO_URL" >/dev/null 2>&1; then
  echo "  ✘ 远程仓库不可访问（认证失败或仓库不存在），中止"
  exit 1
fi
echo "  ✔ 远程仓库可访问"

echo "===== [2/5] 判断本地仓库状态 ====="
CUR_REMOTE="$(git -C "$SKILL_DIR" remote get-url origin 2>/dev/null || true)"
if [ -d "$SKILL_DIR/.git" ] && [ "$CUR_REMOTE" = "$REPO_URL" ]; then
  echo "  ✔ 已是 TFS git 仓库 → 增量 pull 模式"
  echo "===== [3/5] git pull ====="
  cd "$SKILL_DIR" || exit 1
  if gitc pull origin master; then
    echo "===== 完成 ====="
    git log --oneline -3
    hot_reload
    echo "（本脚本不执行任何 push，TFS 仓库不会被改动）"
    exit 0
  else
    echo "  ✘ pull 失败：可能本地有未提交修改，请先检查: git -C $SKILL_DIR status"
    exit 1
  fi
fi
if [ -d "$SKILL_DIR" ]; then
  echo "  ⚠ 目录存在但不是 TFS 仓库（remote=${CUR_REMOTE:-无}）→ 全量 clone 模式"
else
  echo "  - 目录不存在 → 全量 clone 模式"
fi

TS="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="${BACKUP_ROOT}/${SKILL_NAME}.old.${TS}"

echo "===== [4/5] 挪走现有目录 ====="
mkdir -p "$BACKUP_ROOT"
if [ -d "$SKILL_DIR" ]; then
  mv "$SKILL_DIR" "$BACKUP_DIR"
  echo "  ✔ 已挪走: $BACKUP_DIR"
fi

echo "===== [5/5] clone 远程仓库 ====="
if ! gitc clone "$REPO_URL" "$SKILL_DIR"; then
  echo "  ✘ clone 失败"
  if [ -d "$BACKUP_DIR" ]; then
    rm -rf "$SKILL_DIR" 2>/dev/null
    mv "$BACKUP_DIR" "$SKILL_DIR"
    echo "  ↺ 已回滚到原目录"
  fi
  exit 1
fi
echo "  ✔ clone 完成"

echo "===== 验证 ====="
git -C "$SKILL_DIR" log --oneline -5
echo "  remote: $(git -C "$SKILL_DIR" remote get-url origin 2>/dev/null)"
echo "  顶层条目: $(ls "$SKILL_DIR" | tr '\n' ' ')"
echo ""

# ---- 备份保留策略 ----
# 仅在 clone + 验证成功之后执行：失败分支已 exit，备份一定还留着可供回滚。
# 默认保留最近 3 份（BACKUP_KEEP 覆盖，0 = 全删）。名字末段是 YYYYMMDD_HHMMSS，
# 字典序即时间序，所以 sort 后取头部之外的全部删掉。
echo "===== 备份保留（保留最近 ${KEEP} 份）====="
prune_skill_backups "$BACKUP_ROOT" "$SKILL_NAME" "$KEEP" || echo "  ⚠ 清理旧备份失败"

hot_reload
echo "完成。备份目录: ${BACKUP_DIR}（保留最近 ${KEEP} 份，BACKUP_KEEP=0 可全删）"
echo "（本脚本不执行任何 push，TFS 仓库不会被改动）"
