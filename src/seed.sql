-- ============================================================
-- 示例数据初始化
-- ============================================================

-- 清空已有数据（幂等执行）
DELETE FROM cron_execution_log;
DELETE FROM cron_scheduler;

-- -----------------------------------------------------------
-- 任务1：每天早上 8:00 发送邮件报告
-- cron 表达式 "0 8 * * *" 含义：分=0, 时=8, 每天, 每月, 不限星期
-- -----------------------------------------------------------
INSERT INTO cron_scheduler (
    task_name, task_description, cron_expression, schedule_type,
    next_execute_time, status, max_retries
) VALUES (
    'daily_email_report',
    '每天早上8点发送日报邮件给管理层',
    '0 8 * * *',
    'daily',
    -- 计算下次执行时间：当天 08:00，若已过则推到明天
    CASE
        WHEN strftime('%H:%M', 'now', 'localtime') < '08:00'
            THEN datetime(date('now', 'localtime') || ' 08:00:00')
        ELSE
            datetime(date('now', '+1 day', 'localtime') || ' 08:00:00')
    END,
    'active',
    3
);

-- -----------------------------------------------------------
-- 任务2：每小时整点同步数据
-- cron 表达式 "0 * * * *" 含义：分=0, 每小时, 每天, 每月, 不限星期
-- -----------------------------------------------------------
INSERT INTO cron_scheduler (
    task_name, task_description, cron_expression, schedule_type,
    next_execute_time, status, max_retries
) VALUES (
    'hourly_data_sync',
    '每小时整点从远程API同步业务数据到本地数据库',
    '0 * * * *',
    'hourly',
    -- 计算下次执行时间：下一个整点
    datetime(
        strftime('%Y-%m-%d %H:', 'now', 'localtime')
        || '00:00',
        '+1 hour'
    ),
    'active',
    5
);

-- -----------------------------------------------------------
-- 任务3（额外）：每周一早上 9:00 生成周报
-- cron 表达式 "0 9 * * 1" 含义：分=0, 时=9, 不限日, 不限月, 周一
-- -----------------------------------------------------------
INSERT INTO cron_scheduler (
    task_name, task_description, cron_expression, schedule_type,
    next_execute_time, status, max_retries
) VALUES (
    'weekly_report_generation',
    '每周一早上9点自动生成上周业务汇总报告',
    '0 9 * * 1',
    'weekly',
    -- 下一个周一 09:00
    CASE
        -- 如果今天是周一且未到9点，则今天执行
        WHEN strftime('%w', 'now', 'localtime') = '1'
             AND strftime('%H:%M', 'now', 'localtime') < '09:00'
            THEN datetime(date('now', 'localtime') || ' 09:00:00')
        ELSE
            -- 否则找到下一个周一
            datetime(
                date('now', 'localtime',
                     '+' || ((8 - CAST(strftime('%w', 'now', 'localtime') AS INTEGER)) % 7) || ' days'
                ) || ' 09:00:00'
            )
    END,
    'active',
    2
);

-- -----------------------------------------------------------
-- 任务4（额外）：每月1号凌晨 2:00 执行数据清理
-- cron 表达式 "0 2 1 * *" 含义：分=0, 时=2, 日=1, 每月, 不限星期
-- -----------------------------------------------------------
INSERT INTO cron_scheduler (
    task_name, task_description, cron_expression, schedule_type,
    next_execute_time, status, max_retries
) VALUES (
    'monthly_data_cleanup',
    '每月1号凌晨2点清理90天前的过期临时数据',
    '0 2 1 * *',
    'monthly',
    CASE
        WHEN strftime('%d', 'now', 'localtime') = '01'
             AND strftime('%H:%M', 'now', 'localtime') < '02:00'
            THEN datetime(date('now', 'localtime') || ' 02:00:00')
        ELSE
            datetime(date('now', 'start of month', '+1 month', 'localtime') || ' 02:00:00')
    END,
    'active',
    1
);

-- -----------------------------------------------------------
-- 预填一些历史执行日志（模拟过去7天的执行记录）
-- -----------------------------------------------------------
INSERT INTO cron_execution_log (task_id, execute_time, status, duration_ms)
SELECT
    t.task_id,
    datetime('now', 'localtime', '-' || n.offset_hours || ' hours') AS execute_time,
    CASE WHEN n.offset_hours % 7 = 0 THEN 'failed' ELSE 'success' END,
    100 + (n.offset_hours * 13) % 500  -- 模拟不同耗时
FROM cron_scheduler t
JOIN (
    SELECT 8 AS offset_hours UNION ALL
    SELECT 32 UNION ALL
    SELECT 56 UNION ALL
    SELECT 80 UNION ALL
    SELECT 104 UNION ALL
    SELECT 128 UNION ALL
    SELECT 152
) n
WHERE t.task_name = 'hourly_data_sync';

INSERT INTO cron_execution_log (task_id, execute_time, status, duration_ms)
SELECT
    t.task_id,
    datetime('now', 'localtime', '-' || n.offset_days || ' days') AS execute_time,
    'success',
    2000 + (n.offset_days * 137) % 3000
FROM cron_scheduler t
JOIN (
    SELECT 1 AS offset_days UNION ALL
    SELECT 2 UNION ALL
    SELECT 3 UNION ALL
    SELECT 4 UNION ALL
    SELECT 5 UNION ALL
    SELECT 6 UNION ALL
    SELECT 7
) n
WHERE t.task_name = 'daily_email_report';
