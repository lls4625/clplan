-- ClPlan V2 schema 17 with the same fresh-install definitions.
CREATE TABLE task_statuses (
id TEXT PRIMARY KEY,
name TEXT NOT NULL,
color_value INTEGER NOT NULL,
completed INTEGER NOT NULL DEFAULT 0,
sort_order INTEGER NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user'
);

CREATE TABLE tasks (
id TEXT PRIMARY KEY,
title TEXT NOT NULL,
description TEXT NOT NULL DEFAULT '',
type TEXT NOT NULL DEFAULT '',
contact TEXT NOT NULL DEFAULT '',
status_id TEXT NOT NULL,
start_date TEXT NOT NULL DEFAULT '',
start_time TEXT NOT NULL DEFAULT '',
reason TEXT NOT NULL DEFAULT '',
completed_at TEXT,
origin_id TEXT,
parent_task_id TEXT,
source_category_id TEXT,
category_color_value INTEGER NOT NULL DEFAULT 4287532691,
category_icon_name TEXT NOT NULL DEFAULT 'project',
plan_id TEXT,
recurrence_rule_id TEXT,
occurrence_date TEXT,
detached_from_rule INTEGER NOT NULL DEFAULT 0,
reminder_enabled INTEGER NOT NULL DEFAULT 0,
updated_at TEXT NOT NULL
);

CREATE TABLE task_tags (
task_id TEXT NOT NULL,
tag TEXT NOT NULL,
source_tag_id TEXT,
color_value INTEGER NOT NULL DEFAULT 4287532691,
icon_name TEXT NOT NULL DEFAULT 'label',
sort_order INTEGER NOT NULL,
PRIMARY KEY (task_id, tag)
);

CREATE TABLE tag_definitions (
id TEXT PRIMARY KEY,
name TEXT NOT NULL COLLATE NOCASE,
color_value INTEGER NOT NULL,
icon_name TEXT NOT NULL,
sort_order INTEGER NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user'
);

CREATE TABLE task_followups (
id TEXT PRIMARY KEY,
task_id TEXT NOT NULL,
created_at TEXT NOT NULL,
content TEXT NOT NULL
);

CREATE TABLE task_history (
id TEXT PRIMARY KEY,
task_id TEXT NOT NULL,
created_at TEXT NOT NULL,
content TEXT NOT NULL
);

CREATE TABLE app_settings (
key TEXT PRIMARY KEY,
value TEXT NOT NULL
);

CREATE TABLE table_columns (
key_name TEXT PRIMARY KEY,
label TEXT NOT NULL,
visible INTEGER NOT NULL DEFAULT 1,
sort_order INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS contacts (
id TEXT PRIMARY KEY,
name TEXT NOT NULL,
phone TEXT NOT NULL DEFAULT '',
remark TEXT NOT NULL DEFAULT '',
UNIQUE(name, phone)
);

CREATE TABLE IF NOT EXISTS task_contacts (
task_id TEXT NOT NULL,
contact_id TEXT NOT NULL,
name TEXT NOT NULL DEFAULT '',
phone TEXT NOT NULL DEFAULT '',
remark TEXT NOT NULL DEFAULT '',
sort_order INTEGER NOT NULL,
PRIMARY KEY (task_id, contact_id)
);

CREATE TABLE IF NOT EXISTS plan_contacts (
plan_id TEXT NOT NULL,
contact_id TEXT NOT NULL,
name TEXT NOT NULL DEFAULT '',
phone TEXT NOT NULL DEFAULT '',
remark TEXT NOT NULL DEFAULT '',
sort_order INTEGER NOT NULL,
PRIMARY KEY (plan_id, contact_id)
);

CREATE TABLE IF NOT EXISTS category_definitions (
id TEXT PRIMARY KEY,
name TEXT NOT NULL COLLATE NOCASE,
color_value INTEGER NOT NULL,
icon_name TEXT NOT NULL,
sort_order INTEGER NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user'
);

CREATE TABLE IF NOT EXISTS progress_templates (
id TEXT PRIMARY KEY,
name TEXT NOT NULL COLLATE NOCASE,
sort_order INTEGER NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user'
);

CREATE TABLE IF NOT EXISTS progress_template_nodes (
id TEXT PRIMARY KEY,
template_id TEXT NOT NULL,
name TEXT NOT NULL,
color_value INTEGER NOT NULL,
kind TEXT NOT NULL,
sort_order INTEGER NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user'
);

CREATE TABLE IF NOT EXISTS progress_instances (
id TEXT PRIMARY KEY,
owner_type TEXT NOT NULL,
owner_id TEXT NOT NULL,
source_template_id TEXT,
template_name TEXT NOT NULL,
template_name_source TEXT NOT NULL DEFAULT 'user',
current_node_id TEXT NOT NULL,
UNIQUE(owner_type, owner_id)
);

CREATE TABLE IF NOT EXISTS progress_instance_nodes (
id TEXT PRIMARY KEY,
instance_id TEXT NOT NULL,
source_node_id TEXT,
name TEXT NOT NULL,
name_source TEXT NOT NULL DEFAULT 'user',
color_value INTEGER NOT NULL,
kind TEXT NOT NULL,
sort_order INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS plans (
id TEXT PRIMARY KEY,
name TEXT NOT NULL,
description TEXT NOT NULL DEFAULT '',
start_date TEXT NOT NULL,
target_date TEXT NOT NULL,
category_name TEXT NOT NULL DEFAULT '',
source_category_id TEXT,
category_color_value INTEGER NOT NULL DEFAULT 4287532691,
category_icon_name TEXT NOT NULL DEFAULT 'project',
calendar_display_mode TEXT NOT NULL DEFAULT 'whole_period',
reminder_enabled INTEGER NOT NULL DEFAULT 0,
completed_at TEXT,
updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plan_tags (
plan_id TEXT NOT NULL,
name TEXT NOT NULL,
source_tag_id TEXT,
color_value INTEGER NOT NULL,
icon_name TEXT NOT NULL,
sort_order INTEGER NOT NULL,
PRIMARY KEY(plan_id, name)
);

CREATE TABLE IF NOT EXISTS plan_milestones (
id TEXT PRIMARY KEY,
plan_id TEXT NOT NULL,
name TEXT NOT NULL,
milestone_date TEXT NOT NULL,
description TEXT NOT NULL DEFAULT '',
completed INTEGER NOT NULL DEFAULT 0,
sort_order INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS recurrence_rules (
id TEXT PRIMARY KEY,
plan_id TEXT NOT NULL,
title TEXT NOT NULL,
description TEXT NOT NULL DEFAULT '',
start_date TEXT NOT NULL,
end_date TEXT NOT NULL,
start_time TEXT NOT NULL DEFAULT '',
weekdays TEXT NOT NULL DEFAULT '',
enabled INTEGER NOT NULL DEFAULT 1,
progress_template_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS recurrence_exclusions (
plan_id TEXT,
rule_id TEXT NOT NULL,
occurrence_date TEXT NOT NULL,
created_at TEXT NOT NULL,
PRIMARY KEY(rule_id, occurrence_date)
);

CREATE TABLE IF NOT EXISTS task_reminder_rules (
id TEXT PRIMARY KEY,
task_id TEXT NOT NULL,
rule_type TEXT NOT NULL,
offset_minutes INTEGER,
day_offset INTEGER,
time_of_day TEXT,
absolute_at TEXT,
enabled INTEGER NOT NULL DEFAULT 1,
delivery_type TEXT NOT NULL DEFAULT 'notification',
sort_order INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS notification_jobs (
request_id TEXT PRIMARY KEY,
notification_id INTEGER NOT NULL,
task_id TEXT NOT NULL,
reminder_rule_id TEXT,
fire_at_utc TEXT NOT NULL,
state TEXT NOT NULL,
last_error TEXT,
updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS plan_reminder_rules (
id TEXT PRIMARY KEY,
plan_id TEXT NOT NULL,
rule_type TEXT NOT NULL,
offset_minutes INTEGER,
day_offset INTEGER,
time_of_day TEXT,
absolute_at TEXT,
enabled INTEGER NOT NULL DEFAULT 1,
delivery_type TEXT NOT NULL DEFAULT 'notification',
sort_order INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS alarm_jobs (
alarm_id TEXT PRIMARY KEY,
request_id TEXT NOT NULL UNIQUE,
owner_type TEXT NOT NULL,
owner_id TEXT NOT NULL,
reminder_rule_id TEXT NOT NULL,
scheduled_title TEXT NOT NULL DEFAULT '',
fire_at_utc TEXT NOT NULL,
state TEXT NOT NULL,
last_error TEXT,
updated_at TEXT NOT NULL
);

CREATE INDEX tasks_start_date_idx ON tasks(start_date);

CREATE INDEX tasks_status_idx ON tasks(status_id);

CREATE INDEX tasks_parent_idx ON tasks(parent_task_id);

CREATE INDEX followups_task_idx ON task_followups(task_id);

CREATE INDEX history_task_idx ON task_history(task_id);

CREATE INDEX IF NOT EXISTS task_contacts_task_idx ON task_contacts(task_id);

CREATE INDEX IF NOT EXISTS plan_contacts_plan_idx ON plan_contacts(plan_id);

CREATE UNIQUE INDEX IF NOT EXISTS tasks_occurrence_idx
ON tasks(recurrence_rule_id, occurrence_date)
WHERE recurrence_rule_id IS NOT NULL AND occurrence_date IS NOT NULL;

CREATE INDEX IF NOT EXISTS reminder_rules_task_idx
ON task_reminder_rules(task_id, sort_order);

CREATE INDEX IF NOT EXISTS notification_jobs_task_idx
ON notification_jobs(task_id);

CREATE INDEX IF NOT EXISTS plan_reminder_rules_plan_idx
ON plan_reminder_rules(plan_id, sort_order);

CREATE INDEX IF NOT EXISTS alarm_jobs_owner_idx
ON alarm_jobs(owner_type, owner_id);

CREATE INDEX IF NOT EXISTS alarm_jobs_rule_idx
ON alarm_jobs(reminder_rule_id);

INSERT INTO task_statuses VALUES
  ('todo', '未开始', 4287402403, 0, 0, 'system'),
  ('doing', '进行中', 4283006916, 0, 1, 'system'),
  ('waiting', '等待反馈', 4290939445, 0, 2, 'system'),
  ('done', '已完成', 4282357877, 1, 3, 'system');
INSERT INTO tag_definitions VALUES
  ('quadrant-important-urgent', '重要且紧急', 4294913365, 'priority', 0, 'system'),
  ('quadrant-important-not-urgent', '重要不紧急', 4294939904, 'target', 1, 'system'),
  ('quadrant-not-important-urgent', '不重要但紧急', 4281628918, 'schedule', 2, 'system'),
  ('quadrant-not-important-not-urgent', '不重要不紧急', 4279805562, 'checklist', 3, 'system'),
  ('starter-tag-meeting', '会议', 4284569077, 'meeting', 4, 'system'),
  ('starter-tag-review', '复习', 4287587271, 'repeat', 5, 'system'),
  ('starter-tag-outside', '外出', 4281381063, 'location', 6, 'system');
INSERT INTO category_definitions VALUES
  ('starter-category-work', '工作', 4278221567, 'work', 0, 'system'),
  ('starter-category-study', '学习', 4284569077, 'study', 1, 'system'),
  ('starter-category-life', '生活', 4294937896, 'home', 2, 'system');
INSERT INTO progress_templates VALUES
  ('default-progress', '通用进度', 0, 'system');
INSERT INTO progress_template_nodes VALUES
  ('default-todo', 'default-progress', '未开始', 4287402403, 'start', 0, 'system'),
  ('default-doing', 'default-progress', '进行中', 4283006916, 'middle', 1, 'system'),
  ('default-waiting', 'default-progress', '等待反馈', 4290939445, 'middle', 2, 'system'),
  ('default-done', 'default-progress', '已完成', 4282357877, 'end', 3, 'system');
INSERT INTO table_columns VALUES
  ('id', '计划 ID', 0, 0),
  ('name', '计划名称', 1, 1),
  ('description', '计划内容', 1, 2),
  ('category', '分类', 1, 3),
  ('progressTemplate', '进度方案', 1, 4),
  ('progressNode', '进度节点', 1, 5),
  ('tags', '标签', 1, 6),
  ('startDate', '开始日期', 1, 7),
  ('targetDate', '目标日期', 1, 8),
  ('contacts', '联系人', 1, 9),
  ('calendarDisplayMode', '日历显示', 1, 10),
  ('reminderEnabled', '启用提醒', 1, 11),
  ('completedAt', '完成时间', 1, 12),
  ('updatedAt', '修改时间', 1, 13);
PRAGMA user_version = 17;
