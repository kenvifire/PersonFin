/// One account discovered from a bank-sync provider right after claiming a
/// `Connection` (`POST /connections`); not yet linked to any `Account`.
class DiscoveredAccount {
  final String externalAccountId;
  final String name;
  final String currency;
  final double balance;

  DiscoveredAccount({
    required this.externalAccountId,
    required this.name,
    required this.currency,
    required this.balance,
  });

  factory DiscoveredAccount.fromJson(Map<String, dynamic> json) => DiscoveredAccount(
        externalAccountId: json['external_account_id'] as String,
        name: json['name'] as String,
        currency: json['currency'] as String,
        balance: (json['balance'] as num).toDouble(),
      );
}

/// A linked bank connection, as returned by `GET /connections`.
class Connection {
  final int id;
  final String provider;
  final DateTime createdAt;
  final DateTime? lastSyncedAt;
  final String? lastSyncError;

  Connection({
    required this.id,
    required this.provider,
    required this.createdAt,
    required this.lastSyncedAt,
    required this.lastSyncError,
  });

  factory Connection.fromJson(Map<String, dynamic> json) => Connection(
        id: json['id'] as int,
        provider: json['provider'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        // The backend stores/serializes this as naive UTC, with no
        // `Z`/offset suffix. `DateTime.parse` treats a suffix-less string
        // as LOCAL time, which would silently misinterpret a UTC instant
        // as if it were already in the viewer's timezone (e.g. a 14:00 UTC
        // sync would display as "14:00" even for a viewer in Singapore,
        // instead of the correct "22:00"). Appending "Z" tells `parse` the
        // string is UTC, so the resulting `DateTime` is correct — callers
        // still need `.toLocal()` when displaying it.
        lastSyncedAt: json['last_synced_at'] == null
            ? null
            : DateTime.parse('${json['last_synced_at']}Z'),
        lastSyncError: json['last_sync_error'] as String?,
      );
}

/// Result of `POST /connections/{id}/sync`: whether the sync run that just
/// happened succeeded. Deliberately not a full [Connection] — the backend's
/// `ConnectionSyncOut` response carries only these two fields, since the
/// caller already has the connection's `id`/`provider`/`createdAt`.
class ConnectionSyncResult {
  final DateTime? lastSyncedAt;
  final String? lastSyncError;

  ConnectionSyncResult({required this.lastSyncedAt, required this.lastSyncError});

  factory ConnectionSyncResult.fromJson(Map<String, dynamic> json) => ConnectionSyncResult(
        // Same naive-UTC-timestamp handling as `Connection.fromJson` — see
        // its doc comment. This result's `lastSyncedAt` is written
        // straight into a `Connection` by `ConnectionsProvider.syncNow`,
        // so it must be parsed as UTC here too, not just on the initial
        // `GET /connections` load.
        lastSyncedAt: json['last_synced_at'] == null
            ? null
            : DateTime.parse('${json['last_synced_at']}Z'),
        lastSyncError: json['last_sync_error'] as String?,
      );
}

/// One discovered account the user chose to keep, sent to
/// `POST /connections/{id}/link-accounts`.
class LinkAccountSelection {
  final String externalAccountId;
  final String name;
  final String institution;
  final String accountType;
  final String country;

  LinkAccountSelection({
    required this.externalAccountId,
    required this.name,
    required this.institution,
    required this.accountType,
    required this.country,
  });

  Map<String, dynamic> toJson() => {
        'external_account_id': externalAccountId,
        'name': name,
        'institution': institution,
        'account_type': accountType,
        'country': country,
      };
}

/// One `Account` created by linking a discovered balance, as returned by
/// `POST /connections/{id}/link-accounts`. Mirrors the backend's
/// `AccountOut` schema (see `app/schemas/account.py`). Named distinctly from
/// `dashboard.dart`'s `AccountSummary` — a different shape, for the
/// dashboard's net-worth breakdown — to avoid a same-name collision when
/// both are imported together.
class LinkedAccount {
  final int id;
  final String name;
  final String institution;
  final String accountType;
  final DateTime createdAt;
  final int? connectionId;
  final String? country;

  LinkedAccount({
    required this.id,
    required this.name,
    required this.institution,
    required this.accountType,
    required this.createdAt,
    required this.connectionId,
    required this.country,
  });

  factory LinkedAccount.fromJson(Map<String, dynamic> json) => LinkedAccount(
        id: json['id'] as int,
        name: json['name'] as String,
        institution: json['institution'] as String,
        accountType: json['account_type'] as String,
        createdAt: DateTime.parse(json['created_at'] as String),
        connectionId: json['connection_id'] as int?,
        country: json['country'] as String?,
      );
}
