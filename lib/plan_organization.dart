import 'models.dart';

enum PlanSmartView { month, all, today, scheduledToday, overdue, upcoming, favorites, archived }

extension PlanSmartViewLabel on PlanSmartView {
  String get label => switch (this) {
    PlanSmartView.month => '按月查看',
    PlanSmartView.all => '全部日期',
    PlanSmartView.today => '今日专注',
    PlanSmartView.scheduledToday => '今日安排',
    PlanSmartView.overdue => '逾期计划',
    PlanSmartView.upcoming => '未来七天',
    PlanSmartView.favorites => '收藏计划',
    PlanSmartView.archived => '已归档',
  };
}

enum PlanSortOrder { startDate, targetDate, priority, updated, name }

extension PlanSortOrderLabel on PlanSortOrder {
  String get label => switch (this) {
    PlanSortOrder.startDate => '开始日期',
    PlanSortOrder.targetDate => '截止日期',
    PlanSortOrder.priority => '优先级',
    PlanSortOrder.updated => '最近更新',
    PlanSortOrder.name => '计划名称',
  };
}

String planPriorityLabel(int priority) => switch (priority) {
  3 => '高优先级',
  2 => '中优先级',
  1 => '低优先级',
  _ => '无优先级',
};

String planLocalDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

DateTime? parsePlanLocalDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final date = DateTime.tryParse(value);
  return date != null && planLocalDate(date) == value ? date : null;
}

class PlanOrganization {
  const PlanOrganization({
    this.favorite = false,
    this.archived = false,
    this.priority = 0,
    this.focusDate = '',
  });

  final bool favorite;
  final bool archived;
  final int priority;
  final String focusDate;

  PlanOrganization copyWith({
    bool? favorite,
    bool? archived,
    int? priority,
    String? focusDate,
  }) => PlanOrganization(
    favorite: favorite ?? this.favorite,
    archived: archived ?? this.archived,
    priority: priority ?? this.priority,
    focusDate: focusDate ?? this.focusDate,
  );

  factory PlanOrganization.fromMap(Map<String, dynamic> map) =>
      PlanOrganization(
        favorite: map['favorite'] == true,
        archived: map['archived'] == true,
        priority: map['priority'] is int
            ? (map['priority'] as int).clamp(0, 3).toInt() : 0,
        focusDate: map['focusDate'] is String ? map['focusDate'] as String : '',
      );

  Map<String, dynamic> toMap() => {
    'favorite': favorite,
    'archived': archived,
    'priority': priority,
    'focusDate': focusDate,
  };
}

bool matchesPlanSmartView(
  PlanItem plan,
  PlanOrganization organization,
  PlanSmartView view,
  DateTime now, {
  Iterable<TaskItem> pendingTasks = const [],
}) {
  if (view == PlanSmartView.archived) return organization.archived;
  if (organization.archived) return false;
  final today = planLocalDate(now);
  final lastDay = planLocalDate(DateTime(now.year, now.month, now.day + 6));
  bool scheduledBetween(String first, String last) =>
      pendingTasks.any((task) => task.startDate.compareTo(first) >= 0 &&
          task.startDate.compareTo(last) <= 0) ||
      plan.milestones.any((item) => !item.completed &&
          item.date.compareTo(first) >= 0 && item.date.compareTo(last) <= 0);
  return switch (view) {
    PlanSmartView.month || PlanSmartView.all => true,
    PlanSmartView.today => organization.focusDate == today,
    PlanSmartView.scheduledToday => !plan.progress.completed &&
      (plan.startDate == today || plan.targetDate == today ||
       scheduledBetween(today, today)),
    PlanSmartView.overdue =>
      !plan.progress.completed && parsePlanLocalDate(plan.targetDate) != null &&
      plan.targetDate.compareTo(today) < 0,
    PlanSmartView.upcoming => !plan.progress.completed &&
      ((plan.startDate.compareTo(lastDay) <= 0 &&
        plan.targetDate.compareTo(today) >= 0) || scheduledBetween(today, lastDay)),
    PlanSmartView.favorites => organization.favorite,
    PlanSmartView.archived => organization.archived,
  };
}

/// Each whitespace-separated word must appear somewhere in the searchable text.
bool matchesPlanWords(String query, Iterable<String> fields) {
  final words = query.toLowerCase().trim().split(RegExp(r'\s+'));
  final text = fields.join('\n').toLowerCase();
  return words.every(text.contains);
}

Iterable<String> planTaskSearchFields(TaskItem task) sync* {
  yield task.title;
  yield task.description;
  yield task.reason;
  yield task.type;
  if (task.progress != null) {
    yield task.progress!.templateName;
    yield task.progress!.currentNode?.name ?? '';
  }
  yield task.contact;
  yield* task.tags;
  for (final contact in task.contacts) {
    yield contact.name;
    yield contact.phone;
    yield contact.remark;
  }
  yield* task.followups.map((item) => item.text);
}
