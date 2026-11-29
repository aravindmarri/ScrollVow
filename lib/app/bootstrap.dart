import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/database/app_database.dart';
import '../core/database/database_opener.dart';
import '../core/platform/gateway_selector.dart';
import '../core/platform/protection_gateway.dart';
import '../core/platform/protection_models.dart';
import '../core/theme/app_theme.dart';
import '../shared/widgets/sv_logo.dart';
import '../shared/widgets/sv_widgets.dart';
import 'app.dart';
import 'providers.dart';

/// Everything that has to exist before the first real screen can be built.
class AppDependencies {
  const AppDependencies({
    required this.gateway,
    required this.database,
    required this.environment,
    required this.databaseRecovered,
  });

  final ProtectionGateway gateway;
  final AppDatabase database;
  final EnvironmentInfo environment;

  /// The database file was damaged and has been replaced; history was lost.
  final bool databaseRecovered;

  /// Connects to the native engine and opens the database in the
  /// backup-excluded directory the native side provides.
  static Future<AppDependencies> create({ProtectionGateway? gateway}) async {
    final resolved = gateway ?? selectGateway();
    final environment = await resolved.getEnvironmentInfo();
    final opened = await AppDatabaseOpener.open(environment.protectedDataDirectory);
    return AppDependencies(
      gateway: resolved,
      database: opened.database,
      environment: environment,
      databaseRecovered: opened.recoveredFromCorruption,
    );
  }

  /// Wraps [child] in the provider scope that hands these dependencies to
  /// the app.
  ProviderScope scope({required Widget child}) => ProviderScope(
    // Failures are shown to the user immediately. Silently retrying a call to
    // the protection engine would hide exactly the states the UI must report.
    retry: (retryCount, error) => null,
    overrides: [
      gatewayProvider.overrideWithValue(gateway),
      databaseProvider.overrideWithValue(database),
      environmentProvider.overrideWithValue(environment),
      databaseRecoveredProvider.overrideWithValue(databaseRecovered),
    ],
    child: child,
  );
}

/// Root widget: shows the brand mark while dependencies load, then the app.
class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key});

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp> {
  late Future<AppDependencies> _dependencies = AppDependencies.create();

  void _retry() => setState(() => _dependencies = AppDependencies.create());

  @override
  Widget build(BuildContext context) {
    if (isUnsupportedPlatform()) {
      return const _BootstrapShell(
        child: _BootstrapMessage(
          title: 'ScrollVow runs on iPhone',
          message:
              'App blocking relies on Apple’s Screen Time frameworks, which only exist on iOS. '
              'This build cannot protect anything.',
        ),
      );
    }

    return FutureBuilder<AppDependencies>(
      future: _dependencies,
      builder: (context, snapshot) {
        final dependencies = snapshot.data;
        if (dependencies != null) {
          return dependencies.scope(child: const ScrollVowApp());
        }
        if (snapshot.hasError) {
          return _BootstrapShell(
            child: _BootstrapMessage(
              title: 'ScrollVow could not start',
              message:
                  '${SvFailure.describe(snapshot.error!)}\n\nAny protection that was already active '
                  'is enforced by iOS and is not affected by this.',
              onRetry: _retry,
            ),
          );
        }
        return const _BootstrapShell(child: Center(child: SvLogo(size: 96)));
      },
    );
  }
}

class _BootstrapShell extends StatelessWidget {
  const _BootstrapShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: ThemeMode.dark,
    home: Scaffold(body: SafeArea(child: child)),
  );
}

class _BootstrapMessage extends StatelessWidget {
  const _BootstrapMessage({required this.title, required this.message, this.onRetry});

  final String title;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(SvSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SvLogo(size: 72),
            const SizedBox(height: SvSpacing.lg),
            Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: SvSpacing.sm),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: SvSpacing.lg),
              FilledButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}
