import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database/app_database.dart';
import '../core/logging/app_logger.dart';
import '../core/platform/protection_gateway.dart';
import '../core/platform/protection_models.dart';
import '../core/utilities/clock.dart';
import '../features/protection/data/protection_repository.dart';

// Composition root. The three providers that throw are supplied by
// `AppDependencies` at start-up (see bootstrap.dart) and by tests, so nothing
// in the app constructs a gateway or a database on its own.

final gatewayProvider = Provider<ProtectionGateway>(
  (ref) => throw UnimplementedError('gatewayProvider must be overridden at start-up'),
);

final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('databaseProvider must be overridden at start-up'),
);

final environmentProvider = Provider<EnvironmentInfo>(
  (ref) => throw UnimplementedError('environmentProvider must be overridden at start-up'),
);

final clockProvider = Provider<Clock>((ref) => const SystemClock());

final loggerProvider = Provider<AppLogger>((ref) => AppLogger(ref.watch(gatewayProvider)));

final repositoryProvider = Provider<ProtectionRepository>(
  (ref) => ProtectionRepository(
    gateway: ref.watch(gatewayProvider),
    database: ref.watch(databaseProvider),
    clock: ref.watch(clockProvider),
    logger: ref.watch(loggerProvider),
  ),
);

/// True when the gateway reaches the real native engine. When false the UI
/// shows a permanent banner saying nothing is being blocked.
final enforcesProtectionProvider = Provider<bool>(
  (ref) => ref.watch(gatewayProvider).enforcesProtection,
);

/// True when the local database was found damaged at start-up and replaced.
/// Enforcement is unaffected; only locally recorded history is lost.
final databaseRecoveredProvider = Provider<bool>((ref) => false);
