/// Mirrors `app.schemas.account.AccountOut`, trimmed to the fields the
/// upload flow needs to let the user pick an existing account.
class AccountSummaryLite {
  final int id;
  final String name;
  final String institution;
  final String accountType;

  /// The bank-sync connection this account was linked from, or `null` for
  /// a manually-tracked account. Drives whether the detail screen offers
  /// "Confirm no change" (manual only — a synced account's holdings come
  /// from its connection, not a user confirmation).
  final int? connectionId;
  final String? country;

  AccountSummaryLite({
    required this.id,
    required this.name,
    required this.institution,
    required this.accountType,
    this.connectionId,
    this.country,
  });

  factory AccountSummaryLite.fromJson(Map<String, dynamic> json) => AccountSummaryLite(
        id: json['id'] as int,
        name: json['name'] as String,
        institution: json['institution'] as String,
        accountType: json['account_type'] as String,
        connectionId: json['connection_id'] as int?,
        country: json['country'] as String?,
      );
}
