/// Currency codes the backend can convert dashboard/drift figures into.
/// Mirrors `fx.SUPPORTED_CURRENCIES` on the backend exactly; this list is
/// fixed at build time and never re-fetched.
const List<String> supportedCurrencies = ['CAD', 'USD', 'CNY', 'HKD', 'SGD'];

/// Grouping modes the backend accepts for `GET /dashboard/trend`'s `group_by`.
const List<String> groupByOptions = ['none', 'account', 'asset_class', 'currency'];

/// One account's contribution to the dashboard, as returned by
/// `GET /dashboard`.
class AccountSummary {
  final int accountId;
  final String name;
  final DateTime? asOf;
  final double value;

  AccountSummary({
    required this.accountId,
    required this.name,
    required this.asOf,
    required this.value,
  });

  factory AccountSummary.fromJson(Map<String, dynamic> json) => AccountSummary(
        accountId: json['account_id'] as int,
        name: json['name'] as String,
        asOf: json['as_of'] == null ? null : DateTime.parse(json['as_of'] as String),
        value: (json['value'] as num).toDouble(),
      );
}

/// One point on the net-worth-over-time trend line.
class TrendPoint {
  final DateTime takenAt;
  final double netWorth;

  TrendPoint({required this.takenAt, required this.netWorth});

  factory TrendPoint.fromJson(Map<String, dynamic> json) => TrendPoint(
        takenAt: DateTime.parse(json['taken_at'] as String),
        netWorth: (json['net_worth'] as num).toDouble(),
      );
}

/// The full `GET /dashboard` response: net worth, its breakdowns, and the
/// trend line, all expressed in the requested display currency.
class DashboardData {
  final double netWorth;
  final String currency;
  final Map<String, double> byAssetClass;
  final Map<String, double> byCountry;
  final List<AccountSummary> accounts;
  final List<TrendPoint> trend;

  DashboardData({
    required this.netWorth,
    required this.currency,
    required this.byAssetClass,
    required this.byCountry,
    required this.accounts,
    required this.trend,
  });

  factory DashboardData.fromJson(Map<String, dynamic> json) => DashboardData(
        netWorth: (json['net_worth'] as num).toDouble(),
        currency: json['currency'] as String,
        byAssetClass: (json['by_asset_class'] as Map<String, dynamic>)
            .map((key, value) => MapEntry(key, (value as num).toDouble())),
        byCountry: (json['by_country'] as Map<String, dynamic>)
            .map((key, value) => MapEntry(key, (value as num).toDouble())),
        accounts: (json['accounts'] as List)
            .map((entry) => AccountSummary.fromJson(entry as Map<String, dynamic>))
            .toList(),
        trend: (json['trend'] as List)
            .map((entry) => TrendPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
      );
}

/// One point in a single grouped-trend series.
class TrendSeriesPoint {
  final DateTime takenAt;
  final double value;

  TrendSeriesPoint({required this.takenAt, required this.value});

  factory TrendSeriesPoint.fromJson(Map<String, dynamic> json) => TrendSeriesPoint(
        takenAt: DateTime.parse(json['taken_at'] as String),
        value: (json['value'] as num).toDouble(),
      );
}

/// One named series (e.g. an account or asset class) in a grouped trend.
class TrendSeries {
  final String key;
  final List<TrendSeriesPoint> points;

  TrendSeries({required this.key, required this.points});

  factory TrendSeries.fromJson(Map<String, dynamic> json) => TrendSeries(
        key: json['key'] as String,
        points: (json['points'] as List)
            .map((entry) => TrendSeriesPoint.fromJson(entry as Map<String, dynamic>))
            .toList(),
      );
}

/// The full `GET /dashboard/trend` response: one series per group key.
class GroupedTrend {
  final List<TrendSeries> series;

  GroupedTrend({required this.series});

  factory GroupedTrend.fromJson(Map<String, dynamic> json) => GroupedTrend(
        series: (json['series'] as List)
            .map((entry) => TrendSeries.fromJson(entry as Map<String, dynamic>))
            .toList(),
      );
}

/// One group's start value, end value and change over an attribution window,
/// as returned by `GET /dashboard/attribution`.
class AttributionItem {
  final String key;
  final double startValue;
  final double endValue;
  final double change;

  AttributionItem({
    required this.key,
    required this.startValue,
    required this.endValue,
    required this.change,
  });

  factory AttributionItem.fromJson(Map<String, dynamic> json) => AttributionItem(
        key: json['key'] as String,
        startValue: (json['start_value'] as num).toDouble(),
        endValue: (json['end_value'] as num).toDouble(),
        change: (json['change'] as num).toDouble(),
      );
}

/// The single largest holding reported by `GET /dashboard/risk`.
class LargestHolding {
  final String label;
  final String assetClass;
  final double value;
  final double pctOfNetWorth;

  LargestHolding({
    required this.label,
    required this.assetClass,
    required this.value,
    required this.pctOfNetWorth,
  });

  factory LargestHolding.fromJson(Map<String, dynamic> json) => LargestHolding(
        label: json['label'] as String,
        assetClass: json['asset_class'] as String,
        value: (json['value'] as num).toDouble(),
        pctOfNetWorth: (json['pct_of_net_worth'] as num).toDouble(),
      );
}

/// The full `GET /dashboard/risk` response: exposure by currency and the
/// largest single holding (null when there are no holdings).
class RiskSummary {
  final Map<String, double> byCurrency;
  final LargestHolding? largestHolding;

  RiskSummary({required this.byCurrency, required this.largestHolding});

  factory RiskSummary.fromJson(Map<String, dynamic> json) => RiskSummary(
        byCurrency: (json['by_currency'] as Map<String, dynamic>)
            .map((key, value) => MapEntry(key, (value as num).toDouble())),
        largestHolding: json['largest_holding'] == null
            ? null
            : LargestHolding.fromJson(json['largest_holding'] as Map<String, dynamic>),
      );
}
