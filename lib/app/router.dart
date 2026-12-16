import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/vowkey/presentation/vow_keys_screen.dart';
import '../features/accountability/presentation/approval_history_screen.dart';
import '../features/reset/presentation/reset_screen.dart';
import '../features/ai_assistant/presentation/assistant_screen.dart';
import '../features/budgets/presentation/budgets_screen.dart';
import '../features/dashboard/presentation/dashboard_screen.dart';
import '../features/health/presentation/health_screen.dart';
import '../features/history/presentation/change_history_screen.dart';
import '../features/insights/presentation/insights_screen.dart';
import '../features/insights/presentation/week_review_screen.dart';
import '../features/lifesync/presentation/lifesync_screen.dart';
import '../features/onboarding/presentation/onboarding_screen.dart';
import '../features/protection/presentation/protection_controllers.dart';
import '../features/protection/presentation/recovery.dart';
import '../features/schedules/domain/routine_ideas.dart';
import '../features/schedules/domain/schedule_models.dart';
import '../features/schedules/presentation/blocked_lists_screen.dart';
import '../features/schedules/presentation/routine_ideas_screen.dart';
import '../features/schedules/presentation/schedule_editor_screen.dart';
import '../features/schedules/presentation/schedule_screen.dart';
import '../features/schedules/presentation/simulation_screen.dart';
import '../features/schedules/presentation/step_up_screen.dart';
import '../features/backup/presentation/backup_screen.dart';
import '../features/backup/presentation/restore_screen.dart';
import '../features/settings/presentation/about_screens.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/vows/presentation/focus_session_screen.dart';
import '../features/vows/presentation/plan_tomorrow_screen.dart';
import '../features/vows/presentation/vow_detail_screen.dart';
import '../features/vows/presentation/vow_editor_screen.dart';
import '../features/vows/presentation/vows_screen.dart';
import '../shared/widgets/sv_logo.dart';
import '../shared/widgets/sv_widgets.dart';
import 'routes.dart';

export 'routes.dart';

/// Where the app should be, given what the native engine says.
///
/// `null` while the policy has not been read yet. Onboarding is shown until
/// protection has been activated *in the native engine*; a flag in the Flutter
/// database is never taken as proof that protection exists.
final _isActivatedProvider = Provider<bool?>((ref) {
  final policy = ref.watch(policyProvider);
  final setupAgain = ref.watch(setupAgainProvider);
  if (policy.hasError) return false;
  final value = policy.value;
  if (value == null) return null;
  // An unreadable native policy is handled on the dashboard (recovery), not
  // by sending someone who already set up back through onboarding - unless
  // they chose to set up again because there was nothing to restore from.
  if (!value.isReadable) return !setupAgain;
  return value.isActivated;
});

final routerProvider = Provider<GoRouter>((ref) {
  final activated = ref.watch(_isActivatedProvider);

  return GoRouter(
    initialLocation: Routes.loading,
    redirect: (context, state) {
      final location = state.matchedLocation;
      if (activated == null) return location == Routes.loading ? null : Routes.loading;
      if (!activated) {
        return location.startsWith(Routes.onboarding) ? null : Routes.onboarding;
      }
      if (location == Routes.loading || location.startsWith(Routes.onboarding)) {
        return Routes.home;
      }
      return null;
    },
    routes: [
      GoRoute(path: Routes.loading, builder: (context, state) => const _LoadingScreen()),
      GoRoute(
        path: Routes.onboarding,
        builder: (context, state) => const OnboardingScreen(),
        routes: [GoRoute(path: 'restore', builder: (context, state) => const RestoreScreen())],
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) => _HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.home,
                builder: (context, state) => const DashboardScreen(),
                routes: [
                  GoRoute(path: 'health', builder: (context, state) => const HealthScreen()),
                  GoRoute(path: 'reset', builder: (context, state) => const ResetScreen()),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.schedule,
                builder: (context, state) => const ScheduleScreen(),
                routes: [
                  GoRoute(
                    path: 'edit',
                    builder: (context, state) => switch (state.extra) {
                      final RoutineIdea idea => ScheduleEditorScreen(template: idea.schedule),
                      final extra => ScheduleEditorScreen(existing: extra as FocusSchedule?),
                    },
                  ),
                  GoRoute(path: 'ideas', builder: (context, state) => const RoutineIdeasScreen()),
                  GoRoute(
                    path: 'stepup/:scheduleId',
                    builder: (context, state) =>
                        StepUpScreen(scheduleId: state.pathParameters['scheduleId']!),
                  ),
                  GoRoute(path: 'preview', builder: (context, state) => const SimulationScreen()),
                  GoRoute(path: 'lists', builder: (context, state) => const BlockedListsScreen()),
                  GoRoute(path: 'limits', builder: (context, state) => const BudgetsScreen()),
                  GoRoute(path: 'calendar', builder: (context, state) => const LifeSyncScreen()),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.vows,
                builder: (context, state) => const VowsScreen(),
                routes: [
                  // Before ':vowId', so that these two names are never read
                  // as a vow.
                  GoRoute(path: 'new', builder: (context, state) => const VowEditorScreen()),
                  GoRoute(path: 'focus', builder: (context, state) => const FocusSessionScreen()),
                  GoRoute(
                    path: 'tomorrow',
                    builder: (context, state) => const PlanTomorrowScreen(),
                  ),
                  GoRoute(
                    path: ':vowId',
                    builder: (context, state) =>
                        VowDetailScreen(vowId: state.pathParameters['vowId']!),
                    routes: [
                      GoRoute(
                        path: 'edit',
                        builder: (context, state) =>
                            VowEditorScreen(vowId: state.pathParameters['vowId']),
                      ),
                      GoRoute(
                        path: 'schedule',
                        builder: (context, state) => ScheduleEditorScreen(
                          existing: state.extra as FocusSchedule?,
                          vowId: state.pathParameters['vowId'],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.insights,
                builder: (context, state) => const InsightsScreen(),
                routes: [
                  GoRoute(path: 'assistant', builder: (context, state) => const AssistantScreen()),
                  GoRoute(path: 'week', builder: (context, state) => const WeekReviewScreen()),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: Routes.settings,
                builder: (context, state) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    path: 'limitations',
                    builder: (context, state) => const LimitationsScreen(),
                  ),
                  GoRoute(path: 'privacy', builder: (context, state) => const PrivacyScreen()),
                  GoRoute(path: 'shortcuts', builder: (context, state) => const ShortcutsScreen()),
                  GoRoute(path: 'backup', builder: (context, state) => const BackupScreen()),
                  GoRoute(path: 'vowkeys', builder: (context, state) => const VowKeysScreen()),
                  GoRoute(
                    path: 'approvals',
                    builder: (context, state) => const ApprovalHistoryScreen(),
                  ),
                  GoRoute(path: 'recovery', builder: (context, state) => const RecoveryScreen()),
                  GoRoute(
                    path: 'history',
                    builder: (context, state) => const ChangeHistoryScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: SvLogo(size: 96)));
}

/// The five-tab shell: Home, Schedule, Vows, Insights, Settings.
class _HomeShell extends StatelessWidget {
  const _HomeShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) => navigationShell.goBranch(
          index,
          // Tapping the current tab returns to its first screen.
          initialLocation: index == navigationShell.currentIndex,
        ),
        destinations: const [
          NavigationDestination(icon: Icon(SvIcons.home), label: 'Home'),
          NavigationDestination(icon: Icon(SvIcons.schedule), label: 'Schedule'),
          NavigationDestination(icon: Icon(SvIcons.vow), label: 'Vows'),
          NavigationDestination(icon: Icon(SvIcons.insights), label: 'Insights'),
          NavigationDestination(icon: Icon(SvIcons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}
