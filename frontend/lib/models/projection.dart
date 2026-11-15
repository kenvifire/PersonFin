/// One point on a projected value path: the portfolio value at a whole-year
/// offset from today.
class ProjectionPathPoint {
  final int year;
  final double value;

  ProjectionPathPoint({required this.year, required this.value});

  factory ProjectionPathPoint.fromJson(Map<String, dynamic> json) => ProjectionPathPoint(
        year: json['year'] as int,
        value: (json['value'] as num).toDouble(),
      );
}

/// One historical net-worth observation shown alongside a projection.
class ProjectionHistoryPoint {
  final DateTime takenAt;
  final double value;

  ProjectionHistoryPoint({required this.takenAt, required this.value});

  factory ProjectionHistoryPoint.fromJson(Map<String, dynamic> json) => ProjectionHistoryPoint(
        takenAt: DateTime.parse(json['taken_at'] as String),
        value: (json['value'] as num).toDouble(),
      );
}

/// The full `POST /insights/project` response: history, the unchanged and
/// suggested value paths, and the explanation behind them.
class ProjectionResult {
  final List<ProjectionHistoryPoint> history;
  final List<ProjectionPathPoint> unchangedPath;
  final List<ProjectionPathPoint> suggestedPath;
  final String reasoning;
  final Map<String, double> assumedReturns;
  final String disclaimer;

  ProjectionResult({
    required this.history,
    required this.unchangedPath,
    required this.suggestedPath,
    required this.reasoning,
    required this.assumedReturns,
    required this.disclaimer,
  });

  factory ProjectionResult.fromJson(Map<String, dynamic> json) => ProjectionResult(
        history: (json['history'] as List)
            .map((entry) => ProjectionHistoryPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
        unchangedPath: (json['unchanged_path'] as List)
            .map((entry) => ProjectionPathPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
        suggestedPath: (json['suggested_path'] as List)
            .map((entry) => ProjectionPathPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
        reasoning: json['reasoning'] as String,
        assumedReturns: (json['assumed_returns'] as Map<String, dynamic>)
            .map((key, value) => MapEntry(key, (value as num).toDouble())),
        disclaimer: json['disclaimer'] as String,
      );
}
