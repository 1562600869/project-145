-- ============================================================
-- 核心查询：待执行任务检测 & 状态更新 & 日志查询
-- ============================================================

-- ============================================================
-- 查询1：获取当前所有待执行（到期）的任务
-- 条件：status='active' 且 next_execute_time <= 当前时间
-- ============================================================
-- tag::pending-tasks[]
SELECT
    task_id,
    task_name,
    task_description,
    cron_expression,
    schedule_type,
    next_execute_time,
    last_execute_time,
    retry_count,
    max_retries,
    CAST((julianday('now', 'localtime') - julianday(next_execute_time)) * 86400 AS INTEGER)
        AS overdue_seconds   -- 超时秒数，正数表示已延迟
FROM cron_scheduler
WHERE status = 'active'
  AND next_execute_time <= datetime('now', 'localtime')
ORDER BY next_execute_time ASC;
-- end::pending-tasks[]


-- ============================================================
-- 查询2：将到期任务标记为"执行中"（在事务中使用）
-- 模拟调度器拉取任务并加锁的过程
-- ============================================================
-- tag::mark-running[]
UPDATE cron_scheduler
SET
    status          = 'active',  -- SQLite 无行锁，此处保持 active，通过日志追踪状态
    last_execute_time = datetime('now', 'localtime'),
    updated_at      = datetime('now', 'localtime')
WHERE task_id = :task_id
  AND status = 'active'
  AND next_execute_time <= datetime('now', 'localtime');
-- end::mark-running[]


-- ============================================================
-- 查询3：记录任务开始执行（插入 running 日志）
-- ============================================================
-- tag::log-running[]
INSERT INTO cron_execution_log (task_id, execute_time, status)
VALUES (:task_id, datetime('now', 'localtime'), 'running');
-- end::log-running[]


-- ============================================================
-- 查询4：任务执行成功 → 更新日志 + 计算下次执行时间
-- ============================================================
-- tag::task-success[]
-- 4a. 更新执行日志为成功
UPDATE cron_execution_log
SET
    status      = 'success',
    duration_ms = :duration_ms
WHERE task_id   = :task_id
  AND status    = 'running'
  AND log_id    = (
      SELECT MAX(log_id) FROM cron_execution_log
      WHERE task_id = :task_id AND status = 'running'
  );

-- 4b. 更新调度器：重置重试计数，计算下次执行时间
UPDATE cron_scheduler
SET
    next_execute_time = CASE
        -- 每天类型：+1天，保持同一时刻
        WHEN schedule_type = 'daily' THEN
            datetime(next_execute_time, '+1 day')
        -- 每小时类型：+1小时
        WHEN schedule_type = 'hourly' THEN
            datetime(next_execute_time, '+1 hour')
        -- 每周类型：+7天
        WHEN schedule_type = 'weekly' THEN
            datetime(next_execute_time, '+7 days')
        -- 每月类型：下个月同一天同时刻（SQLite 不支持 +1 month 精确，用近似方式）
        WHEN schedule_type = 'monthly' THEN
            datetime(next_execute_time, '+1 month')
        ELSE
            datetime(next_execute_time, '+1 day')  -- 兜底：默认+1天
    END,
    retry_count = 0,   -- 成功则重置重试计数
    updated_at  = datetime('now', 'localtime')
WHERE task_id = :task_id;
-- end::task-success[]


-- ============================================================
-- 查询5：任务执行失败 → 记录错误 + 重试逻辑
-- ============================================================
-- tag::task-failure[]
-- 5a. 更新执行日志为失败
UPDATE cron_execution_log
SET
    status        = 'failed',
    error_message = :error_message,
    duration_ms   = :duration_ms
WHERE task_id   = :task_id
  AND status    = 'running'
  AND log_id    = (
      SELECT MAX(log_id) FROM cron_execution_log
      WHERE task_id = :task_id AND status = 'running'
  );

-- 5b. 更新调度器：累加重试计数，超过上限则暂停任务
UPDATE cron_scheduler
SET
    retry_count = retry_count + 1,
    -- 若未超重试上限：5分钟后重试；否则暂停任务
    next_execute_time = CASE
        WHEN retry_count + 1 <= max_retries THEN
            datetime('now', 'localtime', '+5 minutes')
        ELSE
            next_execute_time  -- 不再重试，保持原计划
    END,
    status = CASE
        WHEN retry_count + 1 > max_retries THEN 'disabled'
        ELSE status
    END,
    updated_at = datetime('now', 'localtime')
WHERE task_id = :task_id;
-- end::task-failure[]


-- ============================================================
-- 查询6：任务执行历史日志（最近 N 条）
-- ============================================================
-- tag::execution-history[]
SELECT
    l.log_id,
    s.task_name,
    s.cron_expression,
    l.execute_time,
    l.status,
    l.error_message,
    l.duration_ms,
    strftime('%s', l.execute_time) AS execute_timestamp
FROM cron_execution_log l
JOIN cron_scheduler s ON s.task_id = l.task_id
ORDER BY l.execute_time DESC
LIMIT :limit;
-- end::execution-history[]


-- ============================================================
-- 查询7：调度器全局状态概览
-- ============================================================
-- tag::scheduler-overview[]
SELECT
    s.task_id,
    s.task_name,
    s.schedule_type,
    s.cron_expression,
    s.status,
    s.next_execute_time,
    s.last_execute_time,
    s.retry_count || '/' || s.max_retries AS retry_info,
    COALESCE(stats.total_runs, 0)         AS total_runs,
    COALESCE(stats.success_runs, 0)       AS success_runs,
    COALESCE(stats.failed_runs, 0)        AS failed_runs,
    ROUND(
        100.0 * COALESCE(stats.success_runs, 0)
        / MAX(COALESCE(stats.total_runs, 1), 1),
        2
    )                                     AS success_rate_pct,
    stats.avg_duration_ms
FROM cron_scheduler s
LEFT JOIN (
    SELECT
        task_id,
        COUNT(*)                                          AS total_runs,
        SUM(CASE WHEN status = 'success' THEN 1 ELSE 0 END) AS success_runs,
        SUM(CASE WHEN status = 'failed'  THEN 1 ELSE 0 END) AS failed_runs,
        ROUND(AVG(duration_ms), 2)                        AS avg_duration_ms
    FROM cron_execution_log
    GROUP BY task_id
) stats ON stats.task_id = s.task_id
ORDER BY s.next_execute_time ASC;
-- end::scheduler-overview[]


-- ============================================================
-- 查询8：暂停 / 恢复任务
-- ============================================================
-- tag::pause-resume[]
-- 暂停任务
UPDATE cron_scheduler
SET status = 'paused', updated_at = datetime('now', 'localtime')
WHERE task_name = :task_name AND status = 'active';

-- 恢复任务（同时将 next_execute_time 刷新为当前时间之后）
UPDATE cron_scheduler
SET
    status = 'active',
    next_execute_time = CASE
        WHEN schedule_type = 'daily' THEN
            CASE
                WHEN strftime('%H:%M', 'now', 'localtime') < substr(cron_expression, 3)
                    THEN datetime(date('now', 'localtime') || ' ' || substr(cron_expression, 3) || ':00')
                ELSE
                    datetime(date('now', '+1 day', 'localtime') || ' ' || substr(cron_expression, 3) || ':00')
            END
        WHEN schedule_type = 'hourly' THEN
            datetime(strftime('%Y-%m-%d %H:', 'now', 'localtime') || '00:00', '+1 hour')
        ELSE
            datetime('now', 'localtime', '+1 hour')  -- 兜底
    END,
    updated_at = datetime('now', 'localtime')
WHERE task_name = :task_name AND status = 'paused';
-- end::pause-resume[]
