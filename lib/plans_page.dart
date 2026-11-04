import 'package:flutter/material.dart' hide Text;

import 'app_controller.dart';
import 'models.dart';
import 'plan_organization.dart';
import 'l10n/preset_text.dart';
import 'l10n/ui_text.dart';
import 'plan_widgets.dart';
import 'stable_filter_chip.dart';
import 'task_editor.dart';
import 'task_widgets.dart';
import 'ui/glass_bottom_navigation.dart';
import 'ui/app_alert.dart';

enum PlanCompletionFilter { unfinished, completed, all }

extension PlanCompletionFilterLabel on PlanCompletionFilter {
  String get label => switch (this) {
    PlanCompletionFilter.unfinished => '未完成',
    PlanCompletionFilter.completed => '已完成',
    PlanCompletionFilter.all => '全部',
  };

  bool matches(PlanItem plan) => switch (this) {
    PlanCompletionFilter.unfinished => !plan.progress.completed,
    PlanCompletionFilter.completed => plan.progress.completed,
    PlanCompletionFilter.all => true,
  };
}

class PlanSearchCriteria {
  const PlanSearchCriteria({
    required this.year,
    required this.month,
    this.categoryName = '',
    this.progressTemplateName = '',
    this.progressNodeName = '',
    this.planKeyword = '',
    this.taskKeyword = '',
    this.tags = const <String>{},
    this.smartView = PlanSmartView.month,
    this.priorities = const <int>{},
    this.matchAllTags = false,
    this.includeTaskContent = true,
    this.currentMonth = false,
  });

  factory PlanSearchCriteria.initial() {
    final now = DateTime.now();
    return PlanSearchCriteria(year: now.year, month: now.month);
  }

  final int year;
  final int month;
  final String categoryName;
  final String progressTemplateName;
  final String progressNodeName;
  final String planKeyword;
  final String taskKeyword;
  final Set<String> tags;
  final PlanSmartView smartView;
  final Set<int> priorities;
  final bool matchAllTags;
  final bool includeTaskContent;
  final bool currentMonth;

  Map<String, dynamic> toMap() => {
    'year': year, 'month': month, 'categoryName': categoryName,
    'progressTemplateName': progressTemplateName,
    'progressNodeName': progressNodeName,
    'planKeyword': planKeyword, 'taskKeyword': taskKeyword,
    'tags': tags.toList(), 'smartView': smartView.name,
    'priorities': priorities.toList(), 'matchAllTags': matchAllTags,
    'includeTaskContent': includeTaskContent, 'currentMonth': currentMonth,
  };

  factory PlanSearchCriteria.fromMap(Map<String, dynamic> map) {
    final now = DateTime.now();
    String string(String key) => map[key] is String ? map[key] as String : '';
    return PlanSearchCriteria(
      year: map['year'] is int ? (map['year'] as int).clamp(1900, 2199).toInt() : now.year,
      month: map['month'] is int ? (map['month'] as int).clamp(1, 12).toInt() : now.month,
      categoryName: string('categoryName'),
      progressTemplateName: string('progressTemplateName'),
      progressNodeName: string('progressNodeName'),
      planKeyword: string('planKeyword'), taskKeyword: string('taskKeyword'),
      tags: map['tags'] is List ? (map['tags'] as List).whereType<String>().toSet() : {},
      smartView: PlanSmartView.values.firstWhere(
        (view) => view.name == map['smartView'], orElse: () => PlanSmartView.month),
      priorities: map['priorities'] is List
          ? (map['priorities'] as List).whereType<int>().where((value) => value >= 0 && value <= 3).toSet()
          : {},
      matchAllTags: map['matchAllTags'] == true,
      includeTaskContent: map['includeTaskContent'] != false,
      currentMonth: map['currentMonth'] == true,
    );
  }

  PlanSearchCriteria copyWith({
    int? year,
    int? month,
    String? categoryName,
    String? progressTemplateName,
    String? progressNodeName,
    String? planKeyword,
    String? taskKeyword,
    Set<String>? tags,
    PlanSmartView? smartView,
    Set<int>? priorities,
    bool? matchAllTags,
    bool? includeTaskContent,
    bool? currentMonth,
  }) => PlanSearchCriteria(
    year: year ?? this.year,
    month: month ?? this.month,
    categoryName: categoryName ?? this.categoryName,
    progressTemplateName: progressTemplateName ?? this.progressTemplateName,
    progressNodeName: progressNodeName ?? this.progressNodeName,
    planKeyword: planKeyword ?? this.planKeyword,
    taskKeyword: taskKeyword ?? this.taskKeyword,
    tags: tags ?? this.tags,
    smartView: smartView ?? this.smartView,
    priorities: priorities ?? this.priorities,
    matchAllTags: matchAllTags ?? this.matchAllTags,
    includeTaskContent: includeTaskContent ?? this.includeTaskContent,
    currentMonth: currentMonth ?? this.currentMonth,
  );

  Iterable<String> _taskFields(TaskItem task, AppController? controller, Locale? locale) sync* {
    yield* planTaskSearchFields(task);
    if (controller == null || locale == null) return;
    yield controller.displayCategoryName(task.sourceCategoryId, task.type, locale);
    yield* task.tagSnapshots.map((tag) => controller.displayTagName(tag, locale));
    final progress = task.progress;
    if (progress != null) {
      yield controller.displayProgressTemplateName(progress, locale);
      if (progress.currentNode != null) {
        yield controller.displayProgressNodeName(progress.currentNode!, locale);
      }
    }
  }

  bool matchesPlan(PlanItem plan, AppController controller, {Locale? locale}) {
    final now = DateTime.now();
    final planTasks = controller.tasks.where((task) => task.planId == plan.id);
    if (!matchesPlanSmartView(plan, controller.organizationOf(plan.id),
        smartView, now, pendingTasks: planTasks.where((task) => !controller.isDone(task)))) return false;
    if (priorities.isNotEmpty && !priorities.contains(controller.organizationOf(plan.id).priority)) return false;
    final selectedYear = currentMonth ? now.year : year;
    final selectedMonth = currentMonth ? now.month : month;
    final monthStart = _dateText(DateTime(selectedYear, selectedMonth, 1));
    final monthEnd = _dateText(DateTime(selectedYear, selectedMonth + 1, 0));
    if (smartView == PlanSmartView.month &&
        (plan.startDate.compareTo(monthEnd) > 0 ||
        plan.targetDate.compareTo(monthStart) < 0)) {
      return false;
    }
    if (categoryName.isNotEmpty && plan.categoryName != categoryName) {
      return false;
    }
    if (progressTemplateName.isNotEmpty &&
        plan.progress.templateName != progressTemplateName) {
      return false;
    }
    if (progressNodeName.isNotEmpty &&
        plan.progress.currentNode?.name != progressNodeName) {
      return false;
    }
    if (planKeyword.trim().isNotEmpty && !matchesPlanWords(planKeyword, [
      plan.name, plan.description, plan.categoryName,
      ...plan.tags.map((tag) => tag.name),
      ...plan.milestones.expand((item) => [item.name, item.description]),
      ...plan.contacts.expand((item) => [item.name, item.phone, item.remark]),
      ...plan.rules.expand((rule) => [rule.title, rule.description]),
      plan.progress.templateName, plan.progress.currentNode?.name ?? '',
      if (locale != null) ...[
        controller.displayCategoryName(plan.sourceCategoryId, plan.categoryName, locale),
        controller.displayProgressTemplateName(plan.progress, locale),
        if (plan.progress.currentNode != null)
          controller.displayProgressNodeName(plan.progress.currentNode!, locale),
        ...plan.tags.map((tag) => controller.displayTagName(tag, locale)),
      ],
      if (includeTaskContent) ...planTasks.expand((task) => _taskFields(task, controller, locale)),
    ])) {
      return false;
    }
    final normalizedTaskKeyword = taskKeyword.trim().toLowerCase();
    if (normalizedTaskKeyword.isNotEmpty &&
        !controller.tasks.any(
          (task) =>
              task.planId == plan.id &&
              matchesPlanWords(normalizedTaskKeyword, _taskFields(task, controller, locale)),
        )) {
      return false;
    }
    final names = plan.tags.map((tag) => tag.name).toSet();
    if (tags.isNotEmpty && !(matchAllTags
        ? tags.every(names.contains) : tags.any(names.contains))) {
      return false;
    }
    return true;
  }

  bool matchesLegacyTask(TaskItem task, {AppController? controller, Locale? locale}) {
    if (priorities.isNotEmpty) return false;
    if (smartView != PlanSmartView.month && smartView != PlanSmartView.all) return false;
    if (planKeyword.trim().isNotEmpty) return false;
    final now = DateTime.now();
    final monthPrefix = '${currentMonth ? now.year : year}-${(currentMonth ? now.month : month).toString().padLeft(2, '0')}';
    if (smartView == PlanSmartView.month && !task.startDate.startsWith(monthPrefix)) return false;
    if (categoryName.isNotEmpty && task.type != categoryName) return false;
    if (progressTemplateName.isNotEmpty &&
        task.progress?.templateName != progressTemplateName) {
      return false;
    }
    if (progressNodeName.isNotEmpty &&
        task.progress?.currentNode?.name != progressNodeName) {
      return false;
    }
    final normalizedTaskKeyword = taskKeyword.trim().toLowerCase();
    if (normalizedTaskKeyword.isNotEmpty &&
        !matchesPlanWords(normalizedTaskKeyword, _taskFields(task, controller, locale))) {
      return false;
    }
    if (tags.isNotEmpty && !(matchAllTags
        ? tags.every(task.tags.contains) : tags.any(task.tags.contains))) return false;
    return true;
  }
}

String _dateText(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

class PlansPage extends StatefulWidget {
  const PlansPage({
    super.key,
    required this.controller,
    required this.filter,
    required this.searchCriteria,
    required this.onFilterChanged,
    required this.onCriteriaChanged,
  });

  final AppController controller;
  final PlanCompletionFilter filter;
  final PlanSearchCriteria searchCriteria;
  final ValueChanged<PlanCompletionFilter> onFilterChanged;
  final ValueChanged<PlanSearchCriteria> onCriteriaChanged;

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  final _running = ValueNotifier<bool>(false);
  late final PageController _pageController = PageController(
    initialPage: widget.filter.index,
  );
  @override
  void didUpdateWidget(covariant PlansPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filter != oldWidget.filter &&
        _pageController.hasClients &&
        _pageController.page?.round() != widget.filter.index) {
      _pageController.animateToPage(
        widget.filter.index,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _running.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 10, 0),
          child: Row(children: [
            Expanded(child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final view in PlanSmartView.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(view.label),
                      selected: widget.searchCriteria.smartView == view,
                      onSelected: (_) => widget.onCriteriaChanged(
                        widget.searchCriteria.copyWith(smartView: view)),
                    ),
                  ),
              ]),
            )),
            MenuAnchor(
              menuChildren: [
                for (final order in PlanSortOrder.values)
                  MenuItemButton(
                    leadingIcon: Icon(widget.controller.planSortOrder == order
                        ? Icons.check : Icons.remove),
                    onPressed: () => _run(() => widget.controller.setPlanSortOrder(order)),
                    child: Text(order.label),
                  ),
                const Divider(),
                MenuItemButton(
                  leadingIcon: Icon(widget.controller.planSortReversed
                      ? Icons.check : Icons.swap_vert),
                  onPressed: () => _run(() => widget.controller.setPlanSortReversed(
                      !widget.controller.planSortReversed)),
                  child: const Text('反向排序'),
                ),
                const Divider(),
                MenuItemButton(onPressed: _saveView, child: const Text('保存当前视图')),
                MenuItemButton(onPressed: _showSavedViews, child: const Text('已保存视图')),
              ],
              builder: (context, menu, _) => IconButton(
                tooltip: localizeUiText(context, '排序与视图'),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                icon: const Icon(Icons.tune),
              ),
            ),
          ]),
        ),
        Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
              child: SegmentedButton<PlanCompletionFilter>(
                segments: PlanCompletionFilter.values
                    .map(
                      (filter) => ButtonSegment(
                        value: filter,
                        label: Text(filter.label),
                      ),
                    )
                    .toList(),
                selected: {widget.filter},
                showSelectedIcon: false,
                onSelectionChanged: (selected) => _selectFilter(selected.first),
              ),
            ),
          ),
        ),
        Expanded(
          child: PageView(
            controller: _pageController,
            onPageChanged: (index) =>
                widget.onFilterChanged(PlanCompletionFilter.values[index]),
            children: PlanCompletionFilter.values
                .map((filter) => _buildPlanList(context, filter))
                .toList(),
          ),
        ),
      ],
    );
  }

  void _selectFilter(PlanCompletionFilter filter) {
    widget.onFilterChanged(filter);
  }

  Widget _buildPlanList(BuildContext context, PlanCompletionFilter filter) {
    final plans =
        widget.controller.plans
            .where(filter.matches)
            .where(
              (plan) =>
                  widget.searchCriteria.matchesPlan(plan, widget.controller,
                    locale: Localizations.localeOf(context)),
            )
            .toList()
          ..sort(widget.controller.comparePlans);
    final legacyTasks =
        widget.controller.tasks
            .where((task) => task.planId == null)
            .where((task) => widget.searchCriteria.matchesLegacyTask(task,
              controller: widget.controller, locale: Localizations.localeOf(context)))
            .toList()
          ..sort(widget.controller.compareTasks);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        18,
        16,
        18,
        AppBottomNavigation.contentBottomPadding(context),
      ),
      children: [
        if (plans.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 42),
            child: Center(
              child: Text(
                filter == PlanCompletionFilter.all
                    ? '暂无计划'
                    : '暂无${filter.label}计划',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        ...plans.map(
          (plan) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: EditablePlanCard(
              key: ValueKey(plan.id),
              plan: plan,
              controller: widget.controller,
            ),
          ),
        ),
        if (filter == PlanCompletionFilter.all && legacyTasks.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text(
            '未归属计划的历史任务',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          ...legacyTasks.map(
            (task) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TaskCard(
                task: task,
                controller: widget.controller,
                nested: task.parentTaskId != null,
                onTap: () =>
                    showTaskEditor(context, widget.controller, task: task),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_running.value) return;
    _running.value = true;
    try {
      await action();
    } catch (error) {
      if (mounted) showAppAlert(context, title: '操作失败',
        message: error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) _running.value = false;
    }
  }

  Future<void> _saveView() => _run(() async {
    final criteria = _viewCriteria();
    await showDialog<String>(
      context: context, barrierDismissible: false,
      builder: (_) => _PlanViewNameDialog(onSave: (name) =>
          widget.controller.savePlanView(name, criteria)),
    );
  });

  Map<String, dynamic> _viewCriteria() => {
      ...widget.searchCriteria.toMap(),
      'completion': widget.filter.name,
      'sort': widget.controller.planSortOrder.name,
      'sortReversed': widget.controller.planSortReversed,
    };

  Future<void> _renameView(String name) => _run(() async {
    await showDialog<String>(context: context, barrierDismissible: false,
      builder: (_) => _PlanViewNameDialog(initialName: name,
        onSave: (value) => widget.controller.renamePlanView(name, value)));
  });

  Future<void> _showSavedViews() => showModalBottomSheet<void>(
    context: context, useSafeArea: true, showDragHandle: false,
    isScrollControlled: true, isDismissible: false, enableDrag: false,
    builder: (sheetContext) => SizedBox(
      height: MediaQuery.sizeOf(sheetContext).height * .6,
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.controller, _running]),
        builder: (context, _) {
          final views = widget.controller.savedPlanViews;
          return PopScope(canPop: !_running.value, child: Column(children: [
            Padding(padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(child: Text('已保存视图', style: Theme.of(context).textTheme.titleLarge)),
                IconButton(tooltip: localizeUiText(context, '关闭'),
                  onPressed: _running.value ? null : () => Navigator.pop(sheetContext),
                  icon: const Icon(Icons.close)),
              ])),
            if (_running.value) const LinearProgressIndicator(),
            Expanded(child: views.isEmpty
              ? const Center(child: Text('暂无保存的视图'))
              : ListView(children: [
                  for (final entry in views.entries)
                    ListTile(
                      key: ValueKey(entry.key),
                      title: RawText(entry.key),
                      onTap: _running.value ? null : () => _run(() async {
                        final order = PlanSortOrder.values.firstWhere(
                          (value) => value.name == entry.value['sort'],
                          orElse: () => PlanSortOrder.startDate);
                        await widget.controller.setPlanSortOrder(order,
                          reversed: entry.value['sortReversed'] == true);
                        if (!mounted || !sheetContext.mounted) return;
                        widget.onCriteriaChanged(PlanSearchCriteria.fromMap(entry.value));
                        widget.onFilterChanged(PlanCompletionFilter.values.firstWhere(
                          (value) => value.name == entry.value['completion'],
                          orElse: () => PlanCompletionFilter.all));
                        Navigator.pop(sheetContext);
                      }),
                      trailing: MenuAnchor(
                        menuChildren: [
                          MenuItemButton(onPressed: _running.value ? null : () => _renameView(entry.key),
                            child: const Text('重命名视图')),
                          MenuItemButton(onPressed: _running.value ? null : () => _run(() =>
                            widget.controller.savePlanView(entry.key, _viewCriteria(), replace: true)),
                            child: const Text('更新为当前条件')),
                          MenuItemButton(onPressed: _running.value ? null : () => _run(() =>
                            widget.controller.deletePlanView(entry.key)),
                            child: const Text('删除视图')),
                        ],
                        builder: (context, menu, _) => IconButton(
                          tooltip: localizeUiText(context, '视图操作'),
                          icon: const Icon(Icons.more_horiz),
                          onPressed: _running.value ? null : () => menu.isOpen ? menu.close() : menu.open(),
                        ),
                      ),
                    ),
                ])),
          ]));
        },
      ),
    ),
  );
}

class _PlanViewNameDialog extends StatefulWidget {
  const _PlanViewNameDialog({this.initialName = '', required this.onSave});
  final String initialName;
  final Future<void> Function(String name) onSave;

  @override
  State<_PlanViewNameDialog> createState() => _PlanViewNameDialogState();
}

class _PlanViewNameDialogState extends State<_PlanViewNameDialog> {
  late final name = TextEditingController(text: widget.initialName);
  String? error;
  bool saving = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (saving) return;
    final value = name.text.trim();
    if (value.isEmpty || value.characters.length > 30) {
      setState(() => error = '视图名称需为 1 至 30 个字符。');
      return;
    }
    setState(() { saving = true; error = null; });
    try {
      await widget.onSave(value);
      if (mounted) Navigator.pop(context, value);
    } catch (exception) {
      if (mounted) setState(() {
        saving = false;
        error = exception.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !saving, child: AlertDialog(
    title: Text(widget.initialName.isEmpty ? '保存当前视图' : '重命名视图'),
    content: TextField(
      controller: name, autofocus: true, maxLength: 30, enabled: !saving,
      decoration: InputDecoration(
        labelText: localizeUiText(context, '视图名称'),
        errorText: error == null ? null : localizeUiText(context, error!),
      ),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('取消')),
      FilledButton(onPressed: saving ? null : _submit, child: Text(saving ? '保存中' : '保存')),
    ],
  ));
}

class PlanSearchDrawer extends StatefulWidget {
  const PlanSearchDrawer({
    super.key,
    required this.controller,
    required this.criteria,
    required this.onChanged,
  });

  final AppController controller;
  final PlanSearchCriteria criteria;
  final ValueChanged<PlanSearchCriteria> onChanged;

  @override
  State<PlanSearchDrawer> createState() => _PlanSearchDrawerState();
}

class _PlanSearchDrawerState extends State<PlanSearchDrawer> {
  late final TextEditingController _planController;
  late final TextEditingController _taskController;

  String _categoryLabel(BuildContext context, String name) {
    final definition = widget.controller.categoryDefinitionForName(name);
    return definition == null
        ? name
        : categoryDefinitionName(definition, Localizations.localeOf(context));
  }

  String _templateLabel(BuildContext context, String name) {
    ProgressTemplate? match;
    for (final template in widget.controller.progressTemplates) {
      if (template.name == name) match = template;
    }
    return match == null
        ? name
        : progressTemplateName(match, Localizations.localeOf(context));
  }

  String _tagLabel(BuildContext context, String name) {
    final definition = widget.controller.tagDefinitionForName(name);
    return definition == null
        ? name
        : tagDefinitionName(definition, Localizations.localeOf(context));
  }

  String _nodeLabel(BuildContext context, String name) {
    for (final template in widget.controller.progressTemplates) {
      if (template.name != widget.criteria.progressTemplateName) continue;
      for (final node in template.nodes) {
        if (node.name == name) {
          return progressNodeName(node, Localizations.localeOf(context));
        }
      }
    }
    return name;
  }

  @override
  void initState() {
    super.initState();
    _planController = TextEditingController(text: widget.criteria.planKeyword);
    _taskController = TextEditingController(text: widget.criteria.taskKeyword);
  }

  @override
  void didUpdateWidget(covariant PlanSearchDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_planController.text != widget.criteria.planKeyword) {
      _planController.text = widget.criteria.planKeyword;
    }
    if (_taskController.text != widget.criteria.taskKeyword) {
      _taskController.text = widget.criteria.taskKeyword;
    }
  }

  @override
  void dispose() {
    _planController.dispose();
    _taskController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentYear = DateTime.now().year;
    final years = <int>{
      currentYear,
      widget.criteria.year,
      ...widget.controller.plans.expand(
        (plan) => [
          int.tryParse(plan.startDate.split('-').first) ?? currentYear,
          int.tryParse(plan.targetDate.split('-').first) ?? currentYear,
        ],
      ),
    }.toList()..sort((a, b) => b.compareTo(a));
    final categories = widget.controller.orderedCategoryNames([
      if (widget.criteria.categoryName.isNotEmpty) widget.criteria.categoryName,
      ...widget.controller.plans
          .map((plan) => plan.categoryName)
          .where((name) => name.isNotEmpty),
    ]);
    final templates = widget.controller.orderedProgressTemplateNames([
      if (widget.criteria.progressTemplateName.isNotEmpty) widget.criteria.progressTemplateName,
      ...widget.controller.plans
          .map((plan) => plan.progress.templateName)
          .where((name) => name.isNotEmpty),
    ]);
    final nodes = [...widget.controller.progressNodeNamesForTemplate(
      widget.criteria.progressTemplateName,
      [
        ...widget.controller.plans.map((plan) => plan.progress),
        ...widget.controller.tasks
            .map((task) => task.progress)
            .whereType<ProgressSnapshot>(),
      ],
    )];
    if (widget.criteria.progressNodeName.isNotEmpty &&
        !nodes.contains(widget.criteria.progressNodeName)) {
      nodes.add(widget.criteria.progressNodeName);
    }
    final tags = widget.controller.orderedTagNames([
      ...widget.criteria.tags,
      ...widget.controller.plans.expand(
        (plan) => plan.tags.map((tag) => tag.name),
      ),
    ]);

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: SizedBox(
                height: 48,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Text(
                      '查询条件',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: localizeUiText(context, '恢复默认条件'),
                        onPressed: () {
                          _planController.clear();
                          _taskController.clear();
                          widget.onChanged(PlanSearchCriteria.initial());
                        },
                        icon: const Icon(Icons.restart_alt),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: localizeUiText(context, '关闭'),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                children: [
                  TextField(
                    controller: _planController,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) => widget.onChanged(
                      widget.criteria.copyWith(planKeyword: value),
                    ),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: localizeUiText(context, '搜索计划内容'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('仅计划内容')),
                      ButtonSegment(value: true, label: Text('含关联任务')),
                    ],
                    selected: {widget.criteria.includeTaskContent},
                    showSelectedIcon: false,
                    onSelectionChanged: (values) => widget.onChanged(
                      widget.criteria.copyWith(includeTaskContent: values.first)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _taskController,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) => widget.onChanged(
                      widget.criteria.copyWith(taskKeyword: value),
                    ),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.task_alt_outlined),
                      labelText: localizeUiText(context, '搜索任务内容'),
                    ),
                  ),
                  const Divider(height: 30),
                  Text('查询日期', style: Theme.of(context).textTheme.titleMedium),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('始终使用当前月'),
                    value: widget.criteria.currentMonth,
                    onChanged: (value) => widget.onChanged(widget.criteria.copyWith(
                      currentMonth: value, smartView: PlanSmartView.month,
                      year: DateTime.now().year,
                      month: DateTime.now().month)),
                  ),
                  const SizedBox(height: 8),
                  if (!widget.criteria.currentMonth)
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('plan-year-${widget.criteria.year}'),
                          initialValue: widget.criteria.year,
                          decoration: InputDecoration(
                            labelText: localizeUiText(context, '年度'),
                          ),
                          items: years
                              .map(
                                (year) => DropdownMenuItem(
                                  value: year,
                                  child: Text('$year 年'),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              widget.onChanged(
                                widget.criteria.copyWith(year: value, smartView: PlanSmartView.month),
                              );
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<int>(
                          key: ValueKey('plan-month-${widget.criteria.month}'),
                          initialValue: widget.criteria.month,
                          decoration: InputDecoration(
                            labelText: localizeUiText(context, '月份'),
                          ),
                          items: List.generate(
                            12,
                            (index) => DropdownMenuItem(
                              value: index + 1,
                              child: Text('${index + 1} 月'),
                            ),
                          ),
                          onChanged: (value) {
                            if (value != null) {
                              widget.onChanged(
                                widget.criteria.copyWith(month: value, smartView: PlanSmartView.month),
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 30),
                  Text('优先级', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final priority in [3, 2, 1, 0])
                      FilterChip(
                        label: Text(planPriorityLabel(priority)),
                        selected: widget.criteria.priorities.contains(priority),
                        onSelected: (selected) {
                          final values = {...widget.criteria.priorities};
                          selected ? values.add(priority) : values.remove(priority);
                          widget.onChanged(widget.criteria.copyWith(priorities: values));
                        },
                      ),
                  ]),
                  const Divider(height: 30),
                  DropdownButtonFormField<String>(
                    key: ValueKey(
                      'plan-category-${widget.criteria.categoryName}',
                    ),
                    initialValue: widget.criteria.categoryName,
                    decoration: InputDecoration(
                      labelText: localizeUiText(context, '分类'),
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部分类')),
                      ...categories.map(
                        (name) => DropdownMenuItem(
                          value: name,
                          child: RawText(_categoryLabel(context, name)),
                        ),
                      ),
                    ],
                    onChanged: (value) => widget.onChanged(
                      widget.criteria.copyWith(categoryName: value ?? ''),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: ValueKey(
                      'plan-template-${widget.criteria.progressTemplateName}',
                    ),
                    initialValue: widget.criteria.progressTemplateName,
                    decoration: InputDecoration(
                      labelText: localizeUiText(context, '进度方案'),
                    ),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('全部进度方案')),
                      ...templates.map(
                        (name) => DropdownMenuItem(
                          value: name,
                          child: RawText(_templateLabel(context, name)),
                        ),
                      ),
                    ],
                    onChanged: (value) => widget.onChanged(
                      widget.criteria.copyWith(
                        progressTemplateName: value ?? '',
                        progressNodeName: '',
                      ),
                    ),
                  ),
                  if (widget.criteria.progressTemplateName.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey(
                        'plan-node-${widget.criteria.progressTemplateName}-'
                        '${widget.criteria.progressNodeName}',
                      ),
                      initialValue: widget.criteria.progressNodeName,
                      decoration: InputDecoration(
                        labelText: localizeUiText(context, '进度节点'),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('该方案全部节点'),
                        ),
                        ...nodes.map(
                          (name) => DropdownMenuItem(
                            value: name,
                            child: RawText(_nodeLabel(context, name)),
                          ),
                        ),
                      ],
                      onChanged: (value) => widget.onChanged(
                        widget.criteria.copyWith(progressNodeName: value ?? ''),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text('标签', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  if (tags.isNotEmpty) ...[
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('任一标签')),
                        ButtonSegment(value: true, label: Text('全部标签')),
                      ],
                      selected: {widget.criteria.matchAllTags},
                      showSelectedIcon: false,
                      onSelectionChanged: (values) => widget.onChanged(
                        widget.criteria.copyWith(matchAllTags: values.first)),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (tags.isEmpty)
                    Text('暂无标签', style: Theme.of(context).textTheme.bodySmall)
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: tags.map((tag) {
                        final selected = widget.criteria.tags.contains(tag);
                        return StableFilterChip(
                          label: _tagLabel(context, tag),
                          selected: selected,
                          onSelected: (value) {
                            final next = {...widget.criteria.tags};
                            value ? next.add(tag) : next.remove(tag);
                            widget.onChanged(
                              widget.criteria.copyWith(tags: next),
                            );
                          },
                        );
                      }).toList(),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
