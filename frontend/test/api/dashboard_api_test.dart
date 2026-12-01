import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personfin/api/api_client.dart';
import 'package:personfin/api/dashboard_api.dart';

void main() {
  group('DashboardApi', () {
    test('getDashboard parses a full dashboard response', () async {
      http.Request? capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'net_worth': 125000.50,
            'currency': 'CAD',
            'by_asset_class': {'Equity': 90000.0, 'Bond': 35000.50},
            'by_country': {'CA': 100000.0, 'US': 25000.50},
            'accounts': [
              {
                'account_id': 1,
                'name': 'Checking',
                'as_of': '2026-11-01',
                'value': 5000.0,
              },
            ],
            'trend': [
              {'taken_at': '2026-10-01', 'net_worth': 120000.0},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final dashboardApi = DashboardApi(apiClient);

      final data = await dashboardApi.getDashboard('CAD');

      expect(capturedRequest!.url.path, '/dashboard');
      expect(capturedRequest!.url.queryParameters['currency'], 'CAD');
      expect(data.netWorth, 125000.50);
      expect(data.currency, 'CAD');
      expect(data.byAssetClass, {'Equity': 90000.0, 'Bond': 35000.50});
      expect(data.byCountry, {'CA': 100000.0, 'US': 25000.50});
      expect(data.accounts, hasLength(1));
      expect(data.accounts.first.accountId, 1);
      expect(data.accounts.first.name, 'Checking');
      expect(data.accounts.first.asOf, DateTime(2026, 11, 1));
      expect(data.accounts.first.value, 5000.0);
      expect(data.trend, hasLength(1));
      expect(data.trend.first.takenAt, DateTime(2026, 10, 1));
      expect(data.trend.first.netWorth, 120000.0);
    });

    test('getDashboard surfaces a 503 as ApiException', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'detail': 'Exchange rate temporarily unavailable, try again shortly'}),
          503,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final dashboardApi = DashboardApi(apiClient);

      expect(
        () => dashboardApi.getDashboard('CAD'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', 503)
            .having((e) => e.message, 'message',
                'Exchange rate temporarily unavailable, try again shortly')),
      );
    });

    test('getTrend parses a grouped-trend response', () async {
      http.Request? capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'series': [
              {
                'key': 'equity',
                'points': [
                  {'taken_at': '2026-10-01', 'value': 500.0},
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final dashboardApi = DashboardApi(apiClient);

      final data = await dashboardApi.getTrend('CAD', 'asset_class');

      expect(capturedRequest!.url.path, '/dashboard/trend');
      expect(capturedRequest!.url.queryParameters['currency'], 'CAD');
      expect(capturedRequest!.url.queryParameters['group_by'], 'asset_class');
      expect(data.series, hasLength(1));
      expect(data.series.first.key, 'equity');
      expect(data.series.first.points.first.takenAt, DateTime(2026, 10, 1));
      expect(data.series.first.points.first.value, 500.0);
    });

    test('getAttribution sends the date range as YYYY-MM-DD and parses items', () async {
      http.Request? capturedRequest;
      final mockClient = MockClient((request) async {
        capturedRequest = request;
        return http.Response(
          jsonEncode({
            'items': [
              {'key': 'equity', 'start_value': 900.0, 'end_value': 1000.0, 'change': 100.0},
              {'key': 'bond', 'start_value': 500.0, 'end_value': 450.0, 'change': -50.0},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final apiClient = ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: mockClient,
        getToken: () => null,
        onUnauthorized: () {},
      );
      final dashboardApi = DashboardApi(apiClient);

      final items = await dashboardApi.getAttribution(
        'CAD',
        'asset_class',
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );

      expect(capturedRequest!.url.path, '/dashboard/attribution');
      expect(capturedRequest!.url.queryParameters['currency'], 'CAD');
      expect(capturedRequest!.url.queryParameters['group_by'], 'asset_class');
      expect(capturedRequest!.url.queryParameters['start_date'], '2026-01-01');
      expect(capturedRequest!.url.queryParameters['end_date'], '2026-02-01');
      expect(items, hasLength(2));
      expect(items.first.key, 'equity');
      expect(items.first.startValue, 900.0);
      expect(items.first.endValue, 1000.0);
      expect(items.first.change, 100.0);
      expect(items.last.key, 'bond');
      expect(items.last.change, -50.0);
    });

    test('getRisk parses by_currency and a nullable largest_holding', () async {
      http.Response riskResponse(Object? largestHolding) => http.Response(
            jsonEncode({
              'by_currency': {'CAD': 1000.0, 'USD': 250.5},
              'largest_holding': largestHolding,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );

      final withHolding = DashboardApi(ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/dashboard/risk');
          expect(request.url.queryParameters['currency'], 'CAD');
          return riskResponse({
            'label': 'VTI',
            'asset_class': 'Equity',
            'value': 600.0,
            'pct_of_net_worth': 0.45,
          });
        }),
        getToken: () => null,
        onUnauthorized: () {},
      ));

      final risk = await withHolding.getRisk('CAD');
      expect(risk.byCurrency, {'CAD': 1000.0, 'USD': 250.5});
      expect(risk.largestHolding, isNotNull);
      expect(risk.largestHolding!.label, 'VTI');
      expect(risk.largestHolding!.assetClass, 'Equity');
      expect(risk.largestHolding!.value, 600.0);
      expect(risk.largestHolding!.pctOfNetWorth, 0.45);

      final withoutHolding = DashboardApi(ApiClient(
        baseUrl: 'https://api.example.com',
        httpClient: MockClient((request) async => riskResponse(null)),
        getToken: () => null,
        onUnauthorized: () {},
      ));

      final emptyRisk = await withoutHolding.getRisk('CAD');
      expect(emptyRisk.largestHolding, isNull);
    });
  });
}
