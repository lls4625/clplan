import 'package:flutter/material.dart' hide Text;

import 'app_controller.dart';
import 'models.dart';
import 'plan_actions.dart';
import 'plan_organization.dart';
import 'l10n/ui_text.dart';
import 'plan_editor.dart';
import 'tag_summary.dart';
import 'task_editor.dart';
import 'ui/app_alert.dart';

class PlanCard extends StatelessWidget {
  const PlanCard({
    super.key,
    required this.plan,
    required this.controller,
    required this.onTap,
    this.onAddTask,
    this.onDelete,
    this.onProgressTap,
    this.progressUpdating = false,
    this.detailed = false,
  });

  final PlanItem plan;
  final AppController controller;
  final VoidCallback onTap;
  final VoidCallback? onAddTask;
  final VoidCallback? onDelete;
  final VoidCallback? onProgressTap;
  final bool progressUpdating;
  final bool detailed;

  @override
  Widget build(BuildContext context) {
    final node = plan.progress.currentNode;
    final organization = controller.organizationOf(plan.id);
    final focused = organization.focusDate == planLocalDate(DateTime.now());
    final overdue = !plan.progress.completed &&
        parsePlanLocalDate(plan.targetDate) != null &&
        plan.targetDate.compareTo(planLocalDate(DateTime.now())) < 0;
    final pendingMilestones = plan.milestones.where((item) => !item.completed).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final completedMilestones = plan.milestones.where((item) => item.completed).length;
    final tasks = controller.tasks
        .where((task) => task.planId == plan.id)
        .toList();
    final completedTasks = tasks.where(controller.isDone).length;
    final color = node?.color ?? Color(plan.categoryColorValue);
    final managementMode = onAddTask != null || onDelete != null;
    final detailedMode = detailed || managementMode;
    final tagsByName = {for (final tag in plan.tags) tag.name: tag};
    final tagItems =
        orderedSelectedTagNames(
          selectedNames: plan.tags.map((tag) => tag.name),
          definitionOrder: controller.tagDefinitions.map((tag) => tag.name),
        ).map((name) {
          final tag = tagsByName[name]!;
          return CardTagItem(
            name: controller.displayTagName(
              tag,
              Localizations.localeOf(context),
            ),
            icon: taskTagIcons[tag.iconName] ?? Icons.label_outline,
            color: Color(tag.colorValue),
          );
        }).toList();
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: RawText(
                      plan.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  if (organization.favorite)
                    const Padding(padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.star, size: 16, color: Colors.amber)),
                  if (node != null) const SizedBox(width: 8),
                  if (node != null)
                    if (detailedMode)
                      _PlanStatusBadge(
                        name: controller.displayProgressNodeName(
                          node,
                          Localizations.localeOf(context),
                        ),
                        color: color,
                        onTap: progressUpdating ? null : onProgressTap,
                        updating: progressUpdating,
                      )
                    else
                      RawText(
                        controller.displayProgressNodeName(
                          node,
                          Localizations.localeOf(context),
                        ),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  PlanOrganizationMenu(plan: plan, controller: controller),
                ],
              ),
              if (organization.priority > 0 || focused || organization.archived || overdue)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 10, runSpacing: 4, children: [
                    if (organization.priority > 0)
                      Text(planPriorityLabel(organization.priority),
                        style: TextStyle(fontSize: 12, color: organization.priority == 3
                          ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary)),
                    if (focused) const Text('今日专注', style: TextStyle(fontSize: 12)),
                    if (organization.archived) const Text('已归档', style: TextStyle(fontSize: 12)),
                    if (overdue) Text('已逾期', style: TextStyle(fontSize: 12,
                      color: Theme.of(context).colorScheme.error)),
                  ]),
                ),
              if (plan.description.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                RawText(
                  plan.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (plan.milestones.isNotEmpty) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: completedMilestones / plan.milestones.length,
                  semanticsLabel: localizeUiText(context, '里程碑'),
                  semanticsValue: '$completedMilestones/${plan.milestones.length}',
                ),
                TextButton(
                  onPressed: () => showPlanMilestones(context, controller, plan.id),
                  child: RawText([
                    '${localizeUiText(context, '里程碑')} $completedMilestones/${plan.milestones.length}',
                    if (pendingMilestones.isNotEmpty)
                      '${pendingMilestones.first.date} ${pendingMilestones.first.name}',
                  ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              ],
              if (detailedMode &&
                  (plan.categoryName.isNotEmpty || plan.contacts.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 5,
                    children: [
                      if (plan.categoryName.isNotEmpty)
                        RawText(
                          '◇ ${controller.displayCategoryName(plan.sourceCategoryId, plan.categoryName, Localizations.localeOf(context))}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      if (plan.contacts.isNotEmpty)
                        RawText(
                          '♙ ${[plan.contacts.first.name, plan.contacts.first.phone].where((value) => value.trim().isNotEmpty).join(' ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              if (detailedMode && tagItems.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: CardTagSummary(items: tagItems),
                ),
              if (detailedMode)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${plan.startDate} — ${plan.targetDate}',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.primary,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$completedTasks/${tasks.length} 项任务',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (plan.milestones.isNotEmpty ||
                                plan.rules.isNotEmpty)
                              Text(
                                [
                                  if (plan.milestones.isNotEmpty)
                                    '${plan.milestones.where((item) => item.completed).length}/${plan.milestones.length} 里程碑',
                                  if (plan.rules.isNotEmpty)
                                    '${plan.rules.where((item) => item.enabled).length} 条周期任务',
                                ].join(' · '),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      if (onAddTask != null)
                        IconButton(
                          tooltip: localizeUiText(context, '新增任务'),
                          visualDensity: VisualDensity.compact,
                          onPressed: onAddTask,
                          icon: const Icon(Icons.add_task_outlined, size: 20),
                        ),
                      if (onDelete != null)
                        IconButton(
                          tooltip: localizeUiText(context, '删除计划'),
                          visualDensity: VisualDensity.compact,
                          onPressed: onDelete,
                          icon: const Icon(Icons.delete_outline, size: 20),
                        ),
                    ],
                  ),
                )
              else ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(Icons.date_range_outlined, size: 15),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '${plan.startDate} — ${plan.targetDate}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      '$completedTasks/${tasks.length} 项任务',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class EditablePlanCard extends StatefulWidget {
  const EditablePlanCard({
    super.key,
    required this.plan,
    required this.controller,
  });

  final PlanItem plan;
  final AppController controller;

  @override
  State<EditablePlanCard> createState() => _EditablePlanCardState();
}

class _EditablePlanCardState extends State<EditablePlanCard> {
  bool _progressUpdating = false;

  @override
  Widget build(BuildContext context) => PlanCard(
    plan: widget.plan,
    controller: widget.controller,
    progressUpdating: _progressUpdating,
    onProgressTap: () => _showProgressPicker(context),
    onTap: () => showPlanEditor(context, widget.controller, plan: widget.plan),
    onAddTask: () => showTaskEditor(
      context,
      widget.controller,
      initialDate: widget.plan.startDate,
      initialPlanId: widget.plan.id,
    ),
    onDelete: () => _deletePlan(context),
  );

  Future<void> _showProgressPicker(BuildContext context) async {
    if (_progressUpdating) return;
    final nodes = [...widget.plan.progress.nodes]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final selectedNodeId = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '更新计划进度',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  RawText(
                    widget.plan.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            ...nodes.map((node) {
              final selected = node.id == widget.plan.progress.currentNodeId;
              final color = node.color;
              return ListTile(
                leading: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                title: RawText(
                  widget.controller.displayProgressNodeName(
                    node,
                    Localizations.localeOf(sheetContext),
                  ),
                ),
                trailing: selected
                    ? Icon(Icons.check_circle, color: color)
                    : null,
                selected: selected,
                onTap: () => Navigator.pop(sheetContext, node.id),
              );
            }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!context.mounted ||
        selectedNodeId == null ||
        selectedNodeId == widget.plan.progress.currentNodeId) {
      return;
    }
    await _saveProgressChange(context, selectedNodeId);
  }

  Future<void> _saveProgressChange(BuildContext context, String nodeId) async {
    if (_progressUpdating) return;
    setState(() => _progressUpdating = true);
    try {
      await widget.controller.setPlanProgress(widget.plan.id, nodeId);
    } catch (error) {
      if (context.mounted) _showMessage(context, _errorMessage(error));
    } finally {
      if (mounted) setState(() => _progressUpdating = false);
    }
  }

  Future<void> _deletePlan(BuildContext context) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('删除计划？'),
            content: RawText(
              localizeUiTextWithArguments(
                dialogContext,
                '确定删除“{0}”吗？存在任务的计划需要先清空任务。',
                [widget.plan.name],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('删除'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    try {
      await widget.controller.deletePlan(widget.plan.id);
    } catch (error) {
      if (context.mounted) _showMessage(context, _errorMessage(error));
    }
  }

  void _showMessage(BuildContext context, String message) {
    showAppAlert(context, title: '操作失败', message: message);
  }

  String _errorMessage(Object error) =>
      error.toString().replaceFirst('Bad state: ', '');
}

class _PlanStatusBadge extends StatelessWidget {
  const _PlanStatusBadge({
    required this.name,
    required this.color,
    this.onTap,
    this.updating = false,
  });

  final String name;
  final Color color;
  final VoidCallback? onTap;
  final bool updating;

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      constraints: const BoxConstraints(maxWidth: 110),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: RawText(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 11),
            ),
          ),
          if (onTap != null || updating) ...[
            const SizedBox(width: 2),
            if (updating)
              SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: color,
                ),
              )
            else
              Icon(Icons.arrow_drop_down, size: 16, color: color),
          ],
        ],
      ),
    );
    if (onTap == null) return badge;
    return Semantics(
      button: true,
      label: '修改计划进度，当前$name',
      child: Tooltip(
        message: '修改计划进度',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          excludeFromSemantics: true,
          onTap: onTap,
          child: badge,
        ),
      ),
    );
  }
}
