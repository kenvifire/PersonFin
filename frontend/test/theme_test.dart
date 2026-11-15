import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personfin/theme.dart';

void main() {
  test('buildAppTheme is dark-only and uses the approved palette', () {
    final theme = buildAppTheme();
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, kColorBackground);
    expect(theme.colorScheme.primary, kColorAccent);
    expect(kColorBackground, const Color(0xFF0E0F14));
    expect(kColorAccent, const Color(0xFF8FA8FF));
    expect(kColorPositive, const Color(0xFF4ADE80));
  });
}
