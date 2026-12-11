# ClPlan

## 原生 iOS 工程（V3）

- 在 Xcode 打开 `ClPlan/ClPlan.xcodeproj`，选择 `ClPlan`。
- 原生工程从 `ClPlan/Vendor/GRDB.swift` 加载 GRDB 7.12.1，源码固定在上游提交 `ba709ef3c4976c5bde0eea7e997d6a7e31ac1c8d`。
- 下方和仓库根目录原有 Flutter 文件是旧版入口，与原生工程分开保留。

基于 Flutter 的本地计划与任务管理应用，当前以 iOS 为主要目标平台。

## 当前能力

- 全年日历、日期计划摘要与双指间距调整
- 按起止日期建立计划，并在计划内管理具体任务
- 计划和任务分开统计，支持周、月、季度、半年和年度周期
- 自定义状态、主题、字号、语言偏好和表格列配置
- SQLite 离线持久化，不声明数据库外键
- XLSX 导入、导出和同 ID 逐字段冲突确认

## iOS 标识

- Bundle ID：`vip.ichiki.javalee.clplan`
- 显示名称：`ClPlan`

## 数据说明

数据库文件名为 `clplan.sqlite3`。`PlanItem` 表示对外展示的计划，`TaskItem` 表示计划内的具体执行任务，任务通过 `plan_id` 关联所属计划。历史数据中的 `parent_task_id` 仍保留用于兼容。

本次交付未执行构建、编译或自动化测试，需由项目维护者手动验证。
