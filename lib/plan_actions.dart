import 'package:flutter/material.dart' hide Text;

import 'app_controller.dart';
import 'l10n/ui_text.dart';
import 'models.dart';
import 'plan_editor.dart';
import 'plan_organization.dart';
import 'ui/app_alert.dart';

class PlanOrganizationMenu extends StatefulWidget {
  const PlanOrganizationMenu({super.key, required this.plan, required this.controller});

  final PlanItem plan;
  final AppController controller;

  @override
  State<PlanOrganizationMenu> createState() => _PlanOrganizationMenuState();
}

class _PlanOrganizationMenuState extends State<PlanOrganizationMenu> {
  bool busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showAppAlert(context,
        title: error is PlanSavedException ? '计划已保存' : '操作失败',
        message: error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final plan = widget.plan;
    final organization = controller.organizationOf(plan.id);
    final focused = organization.focusDate == planLocalDate(DateTime.now());
    final target = parsePlanLocalDate(plan.targetDate);
    final canExtend = !plan.progress.completed && target != null &&
        target.year >= 1900 && target.year <= 2199;
    return MenuAnchor(
      menuChildren: [
        MenuItemButton(
          leadingIcon: Icon(organization.favorite ? Icons.star : Icons.star_border),
          onPressed: busy ? null : () => _run(() => controller.updatePlanOrganization(
            plan.id, (value) => value.copyWith(favorite: !value.favorite))),
          child: Text(organization.favorite ? '取消收藏' : '收藏计划'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.wb_sunny_outlined),
          onPressed: busy || organization.archived ? null : () => _run(() =>
            controller.updatePlanOrganization(plan.id, (value) => value.copyWith(
              focusDate: focused ? '' : planLocalDate(DateTime.now())))),
          child: Text(focused ? '移出今日专注' : '加入今日专注'),
        ),
        SubmenuButton(
          leadingIcon: const Icon(Icons.flag_outlined),
          menuChildren: [
            for (final priority in [3, 2, 1, 0])
              MenuItemButton(
                leadingIcon: Icon(organization.priority == priority
                    ? Icons.check : Icons.remove),
                onPressed: busy ? null : () => _run(() =>
                  controller.updatePlanOrganization(plan.id,
                    (value) => value.copyWith(priority: priority))),
                child: Text(planPriorityLabel(priority)),
              ),
          ],
          child: const Text('优先级'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.checklist_outlined),
          onPressed: plan.milestones.isEmpty ? null : () => showPlanMilestones(
            context, controller, plan.id),
          child: const Text('里程碑清单'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.event_repeat_outlined),
          onPressed: busy || !canExtend ? null : () => _run(() async {
            final current = target!;
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final last = DateTime(2199, 12, 31);
            final initial = current.isAfter(today) ? current : today;
            final picked = await showDatePicker(
              context: context,
              helpText: localizeUiText(context, '延长截止日期'),
              initialDate: initial.isAfter(last) ? last : initial,
              firstDate: current, lastDate: last,
            );
            if (picked != null) await controller.extendPlanTarget(plan.id, picked);
          }),
          child: const Text('延长截止日期'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.copy_outlined),
          onPressed: busy ? null : () => _run(() async {
            final created = await showDialog<PlanItem>(
              context: context, barrierDismissible: false,
              builder: (_) => _PlanStructureDialog(controller: controller, source: plan),
            );
            if (mounted && created != null) {
              await showPlanEditor(context, controller, plan: created);
            }
          }),
          child: const Text('复用计划结构'),
        ),
        MenuItemButton(
          leadingIcon: Icon(organization.archived ? Icons.unarchive_outlined : Icons.archive_outlined),
          onPressed: busy ? null : () => _run(() =>
            controller.updatePlanOrganization(plan.id, (value) => value.copyWith(
              archived: !value.archived))),
          child: Text(organization.archived ? '恢复计划' : '归档计划'),
        ),
      ],
      builder: (context, menu, child) => IconButton(
        tooltip: localizeUiText(context, '计划操作'),
        visualDensity: VisualDensity.compact,
        icon: busy
            ? const SizedBox.square(dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.more_horiz, size: 20),
        onPressed: busy ? null : () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

Future<void> showPlanMilestones(
  BuildContext context, AppController controller, String planId,
) => showModalBottomSheet<void>(
  context: context, useSafeArea: true, showDragHandle: false,
  isScrollControlled: true, isDismissible: false, enableDrag: false,
  builder: (_) => _PlanMilestoneSheet(controller: controller, planId: planId),
);

class _PlanMilestoneSheet extends StatefulWidget {
  const _PlanMilestoneSheet({required this.controller, required this.planId});
  final AppController controller;
  final String planId;

  @override
  State<_PlanMilestoneSheet> createState() => _PlanMilestoneSheetState();
}

class _PlanMilestoneSheetState extends State<_PlanMilestoneSheet> {
  bool busy = false;
  int filter = 0;

  Future<void> _setCompleted(PlanMilestone milestone, bool completed) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.controller.setPlanMilestoneCompleted(
        widget.planId, milestone.id, completed);
    } catch (error) {
      if (mounted) showAppAlert(context, title: '操作失败',
        message: error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final plan = widget.controller.planById(widget.planId);
      final milestones = [...?plan?.milestones]
        ..sort((a, b) {
          final date = a.date.compareTo(b.date);
          return date != 0 ? date : a.sortOrder.compareTo(b.sortOrder);
        });
      final completed = milestones.where((item) => item.completed).length;
      final today = planLocalDate(DateTime.now());
      final visible = milestones.where((item) => filter == 0 ||
          (filter == 1 ? !item.completed : item.completed)).toList();
      return PopScope(canPop: !busy, child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .65,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(children: [
                Expanded(child: Text('里程碑清单', style: Theme.of(context).textTheme.titleLarge)),
                RawText('$completed/${milestones.length}'),
                IconButton(tooltip: localizeUiText(context, '关闭'),
                  onPressed: busy ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('全部')),
                  ButtonSegment(value: 1, label: Text('未完成')),
                  ButtonSegment(value: 2, label: Text('已完成')),
                ],
                selected: {filter}, showSelectedIcon: false,
                onSelectionChanged: (values) => setState(() => filter = values.first),
              ),
            ),
            if (busy) const LinearProgressIndicator(),
            Expanded(child: ListView(
              children: [
                for (final milestone in visible)
                  CheckboxListTile(
                    value: milestone.completed,
                    onChanged: busy ? null : (value) =>
                      _setCompleted(milestone, value ?? false),
                    title: RawText(milestone.name, style: TextStyle(
                      decoration: milestone.completed ? TextDecoration.lineThrough : null)),
                    secondary: !milestone.completed && milestone.date.compareTo(today) <= 0
                        ? Text(milestone.date == today ? '今天' : '已逾期',
                            style: TextStyle(color: milestone.date == today
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.error)) : null,
                    subtitle: RawText([
                      milestone.date,
                      if (milestone.description.isNotEmpty) milestone.description,
                    ].join(' · ')),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
              ],
            )),
          ],
        ),
      ));
    },
  );
}

class _PlanStructureDialog extends StatefulWidget {
  const _PlanStructureDialog({required this.controller, required this.source});
  final AppController controller;
  final PlanItem source;

  @override
  State<_PlanStructureDialog> createState() => _PlanStructureDialogState();
}

class _PlanStructureDialogState extends State<_PlanStructureDialog> {
  late final TextEditingController name = TextEditingController(text: widget.source.name);
  DateTime start = DateTime.now();
  bool saving = false;
  String? error;
  bool includeMilestones = true;
  bool includeRules = true;
  bool includeTags = true;
  bool includeContacts = true;
  PlanItem? committedPlan;

  bool get editingDisabled => saving || committedPlan != null;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    if (committedPlan != null) {
      Navigator.pop(context, committedPlan);
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      final created = await widget.controller.createPlanFromStructure(
        widget.source, start, name.text,
        includeMilestones: includeMilestones, includeRules: includeRules,
        includeTags: includeTags, includeContacts: includeContacts);
      if (mounted) Navigator.pop(context, created);
    } on PlanSavedException catch (exception) {
      if (mounted) setState(() {
        committedPlan = exception.plan;
        saving = false;
        error = exception.toString();
      });
    } catch (exception) {
      if (mounted) setState(() {
        saving = false;
        error = exception.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      title: const Text('复用计划结构'),
      content: SizedBox(width: 360, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: name, enabled: !editingDisabled, maxLength: 100,
            decoration: InputDecoration(labelText: localizeUiText(context, '计划名称')),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('开始日期'), subtitle: RawText(planLocalDate(start)),
            trailing: const Icon(Icons.calendar_today_outlined),
            onTap: editingDisabled ? null : () async {
              final picked = await showDatePicker(
                context: context, initialDate: start,
                firstDate: DateTime(1900), lastDate: DateTime(2199, 12, 31),
              );
              if (mounted && picked != null) setState(() => start = picked);
            },
          ),
          if (widget.source.milestones.isNotEmpty)
            CheckboxListTile(contentPadding: EdgeInsets.zero,
              title: const Text('里程碑'), secondary: RawText('${widget.source.milestones.length}'),
              value: includeMilestones, onChanged: editingDisabled ? null : (value) =>
                setState(() => includeMilestones = value ?? false)),
          if (widget.source.rules.isNotEmpty)
            CheckboxListTile(contentPadding: EdgeInsets.zero,
              title: const Text('周期规则'), secondary: RawText('${widget.source.rules.length}'),
              value: includeRules, onChanged: editingDisabled ? null : (value) =>
                setState(() => includeRules = value ?? false)),
          if (widget.source.tags.isNotEmpty)
            CheckboxListTile(contentPadding: EdgeInsets.zero,
              title: const Text('标签'), value: includeTags,
              onChanged: editingDisabled ? null : (value) => setState(() => includeTags = value ?? false)),
          if (widget.source.contacts.isNotEmpty)
            CheckboxListTile(contentPadding: EdgeInsets.zero,
              title: const Text('联系人'), value: includeContacts,
              onChanged: editingDisabled ? null : (value) => setState(() => includeContacts = value ?? false)),
          if (includeRules && widget.source.rules.any((rule) => rule.enabled))
            const Text('启用的周期规则会生成新任务，并可能按默认设置提醒。'),
          if (error != null) Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ))),
      actions: [
        TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: saving ? null : _save,
          child: Text(saving ? '保存中' : committedPlan != null ? '打开计划' : '创建')),
      ],
    ),
  );
}
