import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:meta/meta.dart';

import '../../../app/providers.dart';
import '../../../core/database/app_database.dart';
import '../../protection/presentation/protection_controllers.dart';

@immutable
class Preferences {
  const Preferences({
    this.themeMode = ThemeMode.system,
    this.aiEnabled = false,
    this.diagnosticsEnabled = false,
    this.reminderMinutes = 0,
    this.goalText,
  });

  final ThemeMode themeMode;

  /// On-device AI is opt-in.
  final bool aiEnabled;

  /// Developer diagnostics are off unless the user turns them on.
  final bool diagnosticsEnabled;

  /// Minutes before a protected window to send a reminder; 0 is off.
  final int reminderMinutes;

  /// The user's own words about what they are protecting time for.
  final String? goalText;

  Preferences copyWith({
    ThemeMode? themeMode,
    bool? aiEnabled,
    bool? diagnosticsEnabled,
    int? reminderMinutes,
    String? goalText,
  }) => Preferences(
    themeMode: themeMode ?? this.themeMode,
    aiEnabled: aiEnabled ?? this.aiEnabled,
    diagnosticsEnabled: diagnosticsEnabled ?? this.diagnosticsEnabled,
    reminderMinutes: reminderMinutes ?? this.reminderMinutes,
    goalText: goalText ?? this.goalText,
  );
}

/// Preferences live in the Flutter database. The few that native code also
/// needs (AI, diagnostics, reminders) are pushed across the bridge when they
/// change and once at start-up, so the two sides cannot disagree for long.
class PreferencesController extends AsyncNotifier<Preferences> {
  @override
  Future<Preferences> build() async {
    final database = ref.watch(databaseProvider);
    final row = await (database.select(
      database.userPreferences,
    )..where((table) => table.id.equals(1))).getSingleOrNull();
    if (row == null) return const Preferences();
    return Preferences(
      themeMode: ThemeMode.values.firstWhere(
        (mode) => mode.name == row.themeMode,
        orElse: () => ThemeMode.system,
      ),
      aiEnabled: row.aiEnabled,
      diagnosticsEnabled: row.diagnosticsEnabled,
      reminderMinutes: row.reminderMinutes,
      goalText: row.goalText,
    );
  }

  Future<void> _save(Preferences preferences) async {
    final database = ref.read(databaseProvider);
    await database
        .into(database.userPreferences)
        .insertOnConflictUpdate(
          UserPreferencesCompanion.insert(
            id: const Value(1),
            themeMode: Value(preferences.themeMode.name),
            aiEnabled: Value(preferences.aiEnabled),
            diagnosticsEnabled: Value(preferences.diagnosticsEnabled),
            reminderMinutes: Value(preferences.reminderMinutes),
            goalText: Value(preferences.goalText),
          ),
        );
    if (ref.mounted) state = AsyncData(preferences);
  }

  Preferences get _current => state.value ?? const Preferences();

  Future<void> setThemeMode(ThemeMode mode) => _save(_current.copyWith(themeMode: mode));

  Future<void> setGoal(String goal) {
    final trimmed = goal.trim();
    return _save(
      Preferences(
        themeMode: _current.themeMode,
        aiEnabled: _current.aiEnabled,
        diagnosticsEnabled: _current.diagnosticsEnabled,
        reminderMinutes: _current.reminderMinutes,
        goalText: trimmed.isEmpty ? null : trimmed,
      ),
    );
  }

  Future<void> setAiEnabled({required bool enabled}) async {
    final gateway = ref.read(gatewayProvider);
    await gateway.setAIEnabled(enabled: enabled);
    await _save(_current.copyWith(aiEnabled: enabled));
    if (ref.mounted) ref.invalidate(aiAvailabilityProvider);
  }

  Future<void> setDiagnosticsEnabled({required bool enabled}) async {
    final gateway = ref.read(gatewayProvider);
    await gateway.setDiagnosticsEnabled(enabled: enabled);
    await _save(_current.copyWith(diagnosticsEnabled: enabled));
  }

  /// Returns false when iOS notifications are not allowed for the app.
  Future<bool> setReminderMinutes(int minutes) async {
    final gateway = ref.read(gatewayProvider);
    final accepted = await gateway.setReminderMinutes(minutes);
    await _save(_current.copyWith(reminderMinutes: accepted ? minutes : 0));
    return accepted;
  }

  /// Re-sends the native-relevant preferences. Called once at start-up.
  Future<void> pushToNative() async {
    final gateway = ref.read(gatewayProvider);
    final preferences = await future;
    await gateway.setAIEnabled(enabled: preferences.aiEnabled);
    await gateway.setDiagnosticsEnabled(enabled: preferences.diagnosticsEnabled);
  }
}

final preferencesProvider = AsyncNotifierProvider<PreferencesController, Preferences>(
  PreferencesController.new,
);
