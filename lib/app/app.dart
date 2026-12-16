import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../features/protection/presentation/protection_controllers.dart';
import '../features/schedules/data/step_up_store.dart';
import '../features/settings/presentation/preferences_controller.dart';
import '../shared/widgets/sv_widgets.dart';
import 'providers.dart';
import 'router.dart';

class ScrollVowApp extends ConsumerStatefulWidget {
  const ScrollVowApp({super.key});

  @override
  ConsumerState<ScrollVowApp> createState() => _ScrollVowAppState();
}

class _ScrollVowAppState extends ConsumerState<ScrollVowApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Make sure native code agrees with the stored preferences from the start.
    Future<void>.microtask(() async {
      try {
        await ref.read(preferencesProvider.notifier).pushToNative();
      } on Object catch (error) {
        if (mounted) ref.read(loggerProvider).failure('startup', 'preference sync', error);
      }
      await _stepUp();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Every return to the foreground re-checks reality: authorization may have
  /// been revoked in Settings, a schedule boundary may have passed, a delayed
  /// change may have become due.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    ref.read(authorizationProvider.notifier).refresh();
    ref.read(protectionStatusProvider.notifier).refresh();
    ref.invalidate(accountabilityProvider);
    ref.invalidate(aiAvailabilityProvider);
    _stepUp();
  }

  /// Schedules that grow a little each week take their due steps.
  Future<void> _stepUp() async {
    if (!mounted) return;
    try {
      await applyDueStepUps(ref);
    } on Object catch (error) {
      if (mounted) ref.read(loggerProvider).failure('step-up', 'due steps', error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(
      preferencesProvider.select((value) => value.value?.themeMode ?? ThemeMode.system),
    );
    final enforces = ref.watch(enforcesProtectionProvider);

    return MaterialApp.router(
      title: 'ScrollVow',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) {
        final content = child ?? const SizedBox.shrink();
        if (enforces) return content;
        // A simulated engine must never look like protection.
        return Column(
          children: [
            Material(
              color: SvStatusColors.of(context).attention,
              child: const SafeArea(bottom: false, child: SvPreviewBanner()),
            ),
            Expanded(
              child: MediaQuery.removePadding(context: context, removeTop: true, child: content),
            ),
          ],
        );
      },
    );
  }
}
