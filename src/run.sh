#!/usr/bin/env bash
# 运行 cron_scheduler SQL 脚本
# 用法: bash src/run.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DB_FILE="${SCRIPT_DIR}/cron_scheduler.db"

# 清理旧数据库（每次重新运行）
rm -f "$DB_FILE"

echo ">>> 正在初始化数据库: $DB_FILE"
echo ""

sqlite3 "$DB_FILE" \
    -header \
    -column \
    -cmd ".read ${SCRIPT_DIR}/cron_scheduler.sql"

echo ""
echo ">>> 执行完成。数据库文件: $DB_FILE"
