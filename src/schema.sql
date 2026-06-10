-- ============================================================
-- cron_scheduler DDL (Data Definition Language)
-- 定时任务调度器表结构定义
-- ============================================================

-- 主表：定时任务注册表
CREATE TABLE IF NOT EXISTS cron_scheduler (
    task_id          INTEGER  PRIMARY KEY AUTOINCREMENT,
    task_name        TEXT     NOT NULL UNIQUE,
    task_description TEXT,
    cron_expression  TEXT     NOT NULL,  -- cron 表达式，如 "0 8 * * *"（每天8点）、"0 * * * *"（每小时）
    schedule_type    TEXT     NOT NULL CHECK (schedule_type IN ('daily', 'hourly', 'weekly', 'monthly', 'custom')),
    next_execute_time DATETIME NOT NULL, -- 下次计划执行时间
    last_execute_time DATETIME,          -- 上次实际执行时间
    status           TEXT     NOT NULL DEFAULT 'active'
                                 CHECK (status IN ('active', 'paused', 'disabled')),
    retry_count      INTEGER  DEFAULT 0, -- 失败重试次数
    max_retries      INTEGER  DEFAULT 3, -- 最大重试次数
    created_at       DATETIME DEFAULT CURRENT_TIMESTAMP,
    updated_at       DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 历史日志表：任务执行记录
CREATE TABLE IF NOT EXISTS cron_execution_log (
    log_id         INTEGER  PRIMARY KEY AUTOINCREMENT,
    task_id        INTEGER  NOT NULL REFERENCES cron_scheduler(task_id) ON DELETE CASCADE,
    execute_time   DATETIME NOT NULL,    -- 实际执行时间
    status         TEXT     NOT NULL CHECK (status IN ('running', 'success', 'failed')),
    error_message  TEXT,                 -- 失败时的错误信息
    duration_ms    INTEGER,              -- 执行耗时（毫秒）
    created_at     DATETIME DEFAULT CURRENT_TIMESTAMP
);

-- 索引：加速待执行任务查询
CREATE INDEX IF NOT EXISTS idx_cron_scheduler_next_execute
    ON cron_scheduler(next_execute_time)
    WHERE status = 'active';

CREATE INDEX IF NOT EXISTS idx_cron_execution_log_task_id
    ON cron_execution_log(task_id, execute_time DESC);
