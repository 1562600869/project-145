-- ============================================================
-- SQLite Cron Scheduler
-- 支持：任务注册、下次执行时间计算、执行状态追踪、历史日志
-- ============================================================

-- ============================================================
-- 1. DDL - 建表
-- ============================================================

-- 定时任务主表
CREATE TABLE IF NOT EXISTS cron_scheduler (
    id                  INTEGER PRIMARY KEY AUTOINCREMENT,
    job_name            TEXT    NOT NULL UNIQUE,
    job_group           TEXT    NOT NULL DEFAULT 'default',
    description         TEXT,
    cron_expression     TEXT    NOT NULL,          -- cron 表达式（展示用，如 '0 8 * * *'）
    schedule_type       TEXT    NOT NULL,          -- 调度类型：daily / hourly / interval
    interval_seconds    INTEGER,                   -- 固定间隔秒数（schedule_type='interval' 时使用）
    scheduled_hour      INTEGER,                   -- 每天定时执行的小时（schedule_type='daily' 时使用）
    scheduled_minute    INTEGER DEFAULT 0,         -- 每天定时执行的分钟
    is_active           INTEGER NOT NULL DEFAULT 1,-- 是否启用：1=启用 0=禁用
    execution_status    TEXT    NOT NULL DEFAULT 'idle',  -- 执行状态：idle / running / success / failed
    last_execution_time TEXT,                       -- 上次执行时间 (ISO 8601)
    next_execution_time TEXT    NOT NULL,           -- 下次执行时间 (ISO 8601)
    max_retries         INTEGER NOT NULL DEFAULT 3, -- 最大重试次数
    retry_count         INTEGER NOT NULL DEFAULT 0, -- 当前重试计数
    created_at          TEXT    NOT NULL DEFAULT (datetime('now', 'localtime')),
    updated_at          TEXT    NOT NULL DEFAULT (datetime('now', 'localtime')),

    -- 约束检查
    CHECK (schedule_type IN ('daily', 'hourly', 'interval')),
    CHECK (execution_status IN ('idle', 'running', 'success', 'failed')),
    CHECK (is_active IN (0, 1)),
    CHECK (scheduled_hour IS NULL OR (scheduled_hour >= 0 AND scheduled_hour <= 23)),
    CHECK (scheduled_minute >= 0 AND scheduled_minute <= 59)
);

-- 执行历史日志表
CREATE TABLE IF NOT EXISTS cron_execution_log (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    job_id           INTEGER NOT NULL,
    job_name         TEXT    NOT NULL,
    execution_time   TEXT    NOT NULL,              -- 计划执行时间
    start_time       TEXT    NOT NULL,              -- 实际开始时间
    end_time         TEXT,                          -- 实际结束时间
    duration_seconds REAL,                          -- 执行耗时（秒）
    status           TEXT    NOT NULL,              -- 状态：running / success / failed
    result_message   TEXT,                          -- 执行结果
    error_message    TEXT,                          -- 错误信息

    CHECK (status IN ('running', 'success', 'failed')),
    FOREIGN KEY (job_id) REFERENCES cron_scheduler(id) ON DELETE CASCADE
);

-- 索引：加速待执行任务查询
CREATE INDEX IF NOT EXISTS idx_scheduler_next_exec
    ON cron_scheduler(next_execution_time, is_active, execution_status);

CREATE INDEX IF NOT EXISTS idx_scheduler_status
    ON cron_scheduler(execution_status);

-- 索引：加速日志查询
CREATE INDEX IF NOT EXISTS idx_log_job_id
    ON cron_execution_log(job_id, start_time);

CREATE INDEX IF NOT EXISTS idx_log_status
    ON cron_execution_log(status);

-- updated_at 自动更新触发器
CREATE TRIGGER IF NOT EXISTS trg_scheduler_updated_at
    AFTER UPDATE ON cron_scheduler
    FOR EACH ROW
BEGIN
    UPDATE cron_scheduler
    SET updated_at = datetime('now', 'localtime')
    WHERE id = NEW.id;
END;


-- ============================================================
-- 2. 插入示例数据
-- ============================================================

-- 任务1：每天早上8点发送邮件
INSERT INTO cron_scheduler (
    job_name, job_group, description,
    cron_expression, schedule_type,
    scheduled_hour, scheduled_minute,
    next_execution_time
) VALUES (
    'daily_email_report',
    'email',
    '每天早上8:00发送日报邮件',
    '0 8 * * *',
    'daily',
    8, 0,
    -- 计算下次执行时间：如果今天8点还没到则为今天8点，否则为明天8点
    CASE
        WHEN time('now', 'localtime') < '08:00:00'
        THEN date('now', 'localtime') || ' 08:00:00'
        ELSE date('now', 'localtime', '+1 day') || ' 08:00:00'
    END
);

-- 任务2：每小时同步数据
INSERT INTO cron_scheduler (
    job_name, job_group, description,
    cron_expression, schedule_type,
    interval_seconds,
    next_execution_time
) VALUES (
    'hourly_data_sync',
    'sync',
    '每小时从外部系统同步数据',
    '0 * * * *',
    'hourly',
    3600,
    -- 下次执行时间：下一个整点
    datetime(strftime('%Y-%m-%d %H:00:00', 'now', 'localtime'), '+1 hour')
);


-- ============================================================
-- 3. 查询当前待执行任务
--    条件：is_active=1 且 next_execution_time <= 当前时间 且 未在执行中
-- ============================================================

-- 视图：待执行任务
CREATE VIEW IF NOT EXISTS v_pending_jobs AS
SELECT
    id,
    job_name,
    job_group,
    description,
    cron_expression,
    schedule_type,
    next_execution_time,
    execution_status,
    retry_count,
    max_retries
FROM cron_scheduler
WHERE is_active = 1
  AND execution_status != 'running'
  AND next_execution_time <= datetime('now', 'localtime')
ORDER BY next_execution_time ASC;

-- 查询待执行任务
SELECT '=== 所有已注册任务 ===' AS info;
SELECT id, job_name, cron_expression, schedule_type,
       execution_status, next_execution_time
FROM cron_scheduler;

SELECT '=== 当前待执行任务 ===' AS info;
SELECT * FROM v_pending_jobs;


-- ============================================================
-- 4. 模拟任务执行流程
--    步骤：标记运行中 → 记录日志 → 执行完成 → 更新状态 → 计算下次时间
-- ============================================================

-- ---- 步骤 4.1: 将待执行任务标记为 running ----
UPDATE cron_scheduler
SET execution_status = 'running',
    last_execution_time = datetime('now', 'localtime'),
    retry_count = 0
WHERE id IN (SELECT id FROM v_pending_jobs);

-- ---- 步骤 4.2: 写入执行开始日志 ----
INSERT INTO cron_execution_log (job_id, job_name, execution_time, start_time, status)
SELECT id, job_name, next_execution_time, datetime('now', 'localtime'), 'running'
FROM cron_scheduler
WHERE execution_status = 'running';

SELECT '=== 执行中的任务 ===' AS info;
SELECT id, job_name, execution_status, last_execution_time
FROM cron_scheduler WHERE execution_status = 'running';

-- ---- 步骤 4.3: 模拟执行成功 —— 更新日志 ----
UPDATE cron_execution_log
SET status = 'success',
    end_time = datetime('now', 'localtime'),
    duration_seconds = ROUND(
        (julianday(datetime('now', 'localtime')) - julianday(start_time)) * 86400, 2
    ),
    result_message = '执行成功'
WHERE status = 'running';

-- ---- 步骤 4.4: 更新任务状态为 success，并计算下次执行时间 ----
UPDATE cron_scheduler
SET execution_status = 'success',
    next_execution_time = CASE schedule_type
        -- 每天定时：下一天的 scheduled_hour:scheduled_minute
        WHEN 'daily' THEN
            date('now', 'localtime', '+1 day')
            || ' '
            || printf('%02d', scheduled_hour)
            || ':'
            || printf('%02d', scheduled_minute)
            || ':00'
        -- 每小时：下一个整点
        WHEN 'hourly' THEN
            datetime(strftime('%Y-%m-%d %H:00:00', 'now', 'localtime'), '+1 hour')
        -- 自定义间隔：当前时间 + interval_seconds 秒
        WHEN 'interval' THEN
            datetime('now', 'localtime', '+' || interval_seconds || ' seconds')
    END
WHERE execution_status = 'running' OR execution_status = 'success';

SELECT '=== 更新后的任务状态 ===' AS info;
SELECT id, job_name, execution_status,
       last_execution_time, next_execution_time
FROM cron_scheduler;


-- ============================================================
-- 5. 模拟任务执行失败的场景
-- ============================================================

-- 先手动将 hourly_data_sync 的下次执行时间设为过去，模拟它再次到期
UPDATE cron_scheduler
SET next_execution_time = datetime('now', 'localtime', '-1 minute'),
    execution_status = 'idle'
WHERE job_name = 'hourly_data_sync';

-- 标记为执行中
UPDATE cron_scheduler
SET execution_status = 'running',
    last_execution_time = datetime('now', 'localtime')
WHERE id IN (SELECT id FROM v_pending_jobs);

-- 写入执行日志
INSERT INTO cron_execution_log (job_id, job_name, execution_time, start_time, status)
SELECT id, job_name, next_execution_time, datetime('now', 'localtime'), 'running'
FROM cron_scheduler
WHERE execution_status = 'running';

-- 模拟执行失败
UPDATE cron_execution_log
SET status = 'failed',
    end_time = datetime('now', 'localtime'),
    duration_seconds = ROUND(
        (julianday(datetime('now', 'localtime')) - julianday(start_time)) * 86400, 2
    ),
    error_message = '连接超时：无法连接到外部数据源'
WHERE status = 'running';

-- 更新任务状态为 failed，增加重试计数
UPDATE cron_scheduler
SET execution_status = 'failed',
    retry_count = retry_count + 1
WHERE execution_status = 'running';

SELECT '=== 失败后的任务状态 ===' AS info;
SELECT id, job_name, execution_status, retry_count, max_retries
FROM cron_scheduler WHERE execution_status = 'failed';

-- 对可重试的失败任务：重置为 idle 以便下次调度
UPDATE cron_scheduler
SET execution_status = 'idle',
    -- 失败后延迟重试：retry_count * 60 秒
    next_execution_time = datetime('now', 'localtime',
        '+' || (retry_count * 60) || ' seconds')
WHERE execution_status = 'failed'
  AND retry_count < max_retries;

SELECT '=== 重试调度后的状态 ===' AS info;
SELECT id, job_name, execution_status,
       retry_count, max_retries, next_execution_time
FROM cron_scheduler;


-- ============================================================
-- 6. 实用查询
-- ============================================================

-- 6.1 查看所有任务概览
SELECT '=== 任务概览 ===' AS info;
SELECT
    s.id,
    s.job_name,
    s.job_group,
    s.cron_expression,
    s.is_active,
    s.execution_status,
    s.next_execution_time,
    s.last_execution_time,
    COUNT(l.id) AS total_executions,
    SUM(CASE WHEN l.status = 'success' THEN 1 ELSE 0 END) AS success_count,
    SUM(CASE WHEN l.status = 'failed'  THEN 1 ELSE 0 END) AS fail_count
FROM cron_scheduler s
LEFT JOIN cron_execution_log l ON s.id = l.job_id
GROUP BY s.id;

-- 6.2 查看执行历史日志
SELECT '=== 执行历史日志 ===' AS info;
SELECT
    l.id AS log_id,
    l.job_name,
    l.execution_time,
    l.start_time,
    l.end_time,
    l.duration_seconds,
    l.status,
    COALESCE(l.result_message, l.error_message) AS message
FROM cron_execution_log l
ORDER BY l.start_time DESC;

-- 6.3 查询超过最大重试次数的失败任务（需要人工介入）
SELECT '=== 需要人工介入的任务 ===' AS info;
SELECT id, job_name, execution_status, retry_count, max_retries
FROM cron_scheduler
WHERE execution_status = 'failed'
  AND retry_count >= max_retries;
