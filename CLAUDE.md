# ccrl97626710 - qwen (qwen3.7-max)

用SQLite实现一个`cron_scheduler`表，支持定时任务注册、下次执行时间计算、执行状态追踪和历史日志。创建DDL、插入示例数据（每天8点发邮件/每小时同步数据），编写查询当前待执行任务并更新状态的SQL。

## Requirements
- Language: SQL
- Type: 从零开发
- Model: qwen
- 工作目录: project-145/qwen/
- 必须在 project-145/qwen/src/ 目录下创建所有代码文件
- 不要修改其他目录的文件
- Make sure the code is runnable