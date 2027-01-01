class SubjectModel {
  int id;
  String name;
  bool isNatural, isCommon, isDownloaded, isEntranceDownloaded;
  bool? hasGrades;

  /// Cached remote counts persisted to SQLite.
  int entranceCount;
  int modelCount;

  SubjectModel({
    required this.id,
    required this.name,
    required this.isNatural,
    this.isCommon = false,
    this.hasGrades,
    this.isDownloaded = false,
    this.isEntranceDownloaded = false,
    this.entranceCount = 0,
    this.modelCount = 0,
  });

  /// Whether a subject organizes content into flat Sections (e.g. `SAT`, `English`)
  /// instead of Grades 9–12.
  ///
  /// Kept separate from [isCommon] so shared subjects like `Mathematics` can have
  /// `is_common = true` while still showing Grade 9–12 tabs.
  static bool usesSectionsLayoutForName(
    String subjectName, {
    bool? hasGrades,
  }) {
    if (hasGrades != null) return !hasGrades;
    final lower = subjectName.trim().toLowerCase();
    return lower == 'sat' ||
        lower == 'english' ||
        lower.contains('scholastic') ||
        lower.contains('aptitude');
  }

  /// Resolves section-vs-graded layout from route arguments cleanly,
  /// preferring explicit `uses_sections` / `has_grades` over subject name.
  static bool usesSectionsFromArgs(
    Map<dynamic, dynamic> args, {
    required String title,
  }) {
    if (args['uses_sections'] is bool) {
      return args['uses_sections'] as bool;
    }
    if (args['has_grades'] is bool) {
      return !(args['has_grades'] as bool);
    }
    return usesSectionsLayoutForName(title);
  }

  bool get usesSectionsLayout =>
      usesSectionsLayoutForName(name, hasGrades: hasGrades);

  factory SubjectModel.fromJson(Map<String, dynamic> json) {
    final rawHasGrades = json['has_grades'];
    final bool? parsedHasGrades = rawHasGrades is bool
        ? rawHasGrades
        : (rawHasGrades is num ? rawHasGrades != 0 : null);

    return SubjectModel(
      id: json['id'],
      name: json['name'],
      isNatural: json['is_natural'],
      isCommon: json['is_common'],
      hasGrades: parsedHasGrades,
    );
  }

  factory SubjectModel.fromMap(Map<String, dynamic> map) {
    return SubjectModel(
      id: map['id'],
      name: map['name'],
      isNatural: map['is_natural'] == 1,
      isCommon: map['is_common'] == 1,
      isDownloaded: map['is_downloaded'] == 1,
      isEntranceDownloaded: (map['is_entrance_downloaded'] ?? 0) == 1,
      entranceCount: map['entrance_count'] as int? ?? 0,
      modelCount: map['model_count'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'is_natural': isNatural ? 1 : 0,
      'is_common': isCommon ? 1 : 0,
      'is_downloaded': isDownloaded ? 1 : 0,
      'is_entrance_downloaded': isEntranceDownloaded ? 1 : 0,
      'entrance_count': entranceCount,
      'model_count': modelCount,
    };
  }
}
