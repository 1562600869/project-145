-- ============================================================
-- run_all.sql — 一键运行完整演示
-- 使用方式: sqlite3 cron.db < run_all.sql
-- ============================================================

.headers on
.mode column
.width 4 22 8 12 20 20 8 6

-- 1. 建表
SELECT '========== [1/6] 创建表结构 ==========' AS step;
.read schema.sql

-- 2. 填充示例数据
SELECT '========== [2/6] 插入示例任务与历史日志 ==========' AS step;
.read seed.sql

-- 3. 查看当前所有调度任务
SELECT '========== [3/6] 当前调度任务列表 ==========' AS step;
SELECT
    task_id,
    task_name,
    schedule_type,
    cron_expression,
    status,
    next_execute_time,
    retry_count || '/' || max_retries AS retries
FROM cron_scheduler
ORDER BY next_execute_time;

-- 4. 查询待执行（到期）任务
SELECT '========== [4/6] 查询当前待执行任务 ==========' AS step;
SELECT
    task_id,
    task_name,
    cron_expression,
    next_execute_time,
    CAST((julianday('now', 'localtime') - julianday(next_execute_time)) * 86400 AS INTEGER)
        AS overdue_seconds
FROM cron_scheduler
WHERE status = 'active'
  AND next_execute_time <= datetime('now', 'localtime')
ORDER BY next_execute_time;

-- 5. 模拟执行一个到期任务（以 hourly_data_sync 为例）
SELECT '========== [5/6] 模拟执行 hourly_data_sync ==========' AS step;

-- 5a. 记录执行开始
INSERT INTO cron_execution_log (task_id, execute_time, status)
SELECT task_id, datetime('now', 'localtime'), 'running'
FROM cron_scheduler
WHERE task_name = 'hourly_data_sync'
  AND status = 'active'
  AND next_execute_time <= datetime('now', 'localtime');

-- 5b. 模拟执行成功：更新日志
UPDATE cron_execution_log
SET status = 'success', duration_ms = 342
WHERE task_id = (SELECT task_id FROM cron_scheduler WHERE task_name = 'hourly_data_sync')
  AND status = 'running'
  AND log_id = (
      SELECT MAX(log_id) FROM cron_execution_log
      WHERE task_id = (SELECT task_id FROM cron_scheduler WHERE task_name = 'hourly_data_sync')
        AND status = 'running'
  );

-- 5c. 更新调度器状态：推进下次执行时间
UPDATE cron_scheduler
SET
    last_execute_time = datetime('now', 'localtime'),
    next_execute_time = datetime(next_execute_time, '+1 hour'),
    retry_count = 0,
    updated_at = datetime('now', 'localtime')
WHERE task_name = 'hourly_data_sync';

-- 6. 查看执行后全局状态
SELECT '========== [6/6] 执行后调度器全局概览 ==========' AS step;
SELECT
    s.task_name,
    s.schedule_type,
    s.status,
    s.next_execute_time,
    s.last_execute_time,
    COALESCE(stats.total_runs, 0)   AS runs,
    COALESCE(stats.success_runs, 0) AS ok,
    COALESCE(stats.failed_runs, 0)  AS fail,
    ROUND(
        100.0 * COALESCE(stats.success_runs, 0)
        / MAX(COALESCE(stats.total_runs, 1), 1), 2
    ) AS success_pct
FROM cron_scheduler s
LEFT JOIN (
    SELECT
        task_id,
        COUNT(*) AS total_runs,
        SUM(CASE WHEN status = 'success' THEN 1 ELSE 0 END) AS success_runs,
        SUM(CASE WHEN status = 'failed'  THEN 1 ELSE 0 END) AS failed_runs
    FROM cron_execution_log
    GROUP BY task_id
) stats ON stats.task_id = s.task_id
ORDER BY s.next_execute_time;

-- 7. 最近执行日志
SELECT '========== 最近10条执行日志 ==========' AS step;
SELECT
    l.log_id,
    s.task_name,
    l.execute_time,
    l.status,
    l.duration_ms
FROM cron_execution_log l
JOIN cron_scheduler s ON s.task_id = l.task_id
ORDER BY l.execute_time DESC
LIMIT 10;
