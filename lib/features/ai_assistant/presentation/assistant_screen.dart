import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../app/routes.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/sv_widgets.dart';
import '../../insights/domain/deterministic_insights.dart';
import '../../insights/presentation/insights_controller.dart';
import '../../protection/presentation/protection_controllers.dart';

enum _Author { user, assistant }

class _Message {
  const _Message(this.author, this.text, {this.generated = false});

  final _Author author;
  final String text;

  /// Written by the on-device model rather than by plain code.
  final bool generated;
}

/// The local productivity assistant.
///
/// It is read-only by construction. It is handed a list of facts about the
/// schedule and recorded history, and it returns text. There is no path from
/// this screen - or from the model behind it - to the calls that change
/// protection. Asking it to "unlock" something gets an explanation of where
/// changes are made.
///
/// The conversation lives in this widget's memory only. It is not written to
/// the database and never appears in diagnostics.
class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Message> _messages = [];
  bool _thinking = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _ask(String question) async {
    final text = question.trim();
    if (text.isEmpty || _thinking) return;
    _input.clear();
    setState(() {
      _messages.add(_Message(_Author.user, text));
      _thinking = true;
    });
    _scrollToEnd();

    final gateway = ref.read(gatewayProvider);
    final logger = ref.read(loggerProvider);
    final aiAvailable = ref.read(aiAvailabilityProvider).value?.isAvailable ?? false;

    _Message reply;
    try {
      final data = await ref.read(insightsProvider.future);
      final local = DeterministicInsights.answer(text, data);
      reply = _Message(
        _Author.assistant,
        local ??
            'I can tell you about your schedule, your protected hours, your streak and ways to '
                'improve your routine. I cannot change settings or lift protection.',
      );
      if (aiAvailable) {
        try {
          final generated = await gateway.askAssistant(text, data.facts);
          if (generated.success && generated.text.isNotEmpty) {
            reply = _Message(_Author.assistant, generated.text, generated: true);
          }
        } on Object catch (error) {
          // The model is a convenience. If it cannot be reached, the answer
          // written by plain code above stands.
          logger.failure('ai', 'assistant model', error);
        }
      }
    } on Object catch (error) {
      // The failure is recorded without the question that caused it.
      logger.failure('ai', 'assistant', error);
      reply = const _Message(
        _Author.assistant,
        'I could not read your statistics just now. Please try again.',
      );
    }
    if (!mounted) return;
    setState(() {
      _messages.add(reply);
      _thinking = false;
    });
    _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      final duration = svMotion(context);
      if (duration == Duration.zero) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: duration, curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final aiAvailable = ref.watch(aiAvailabilityProvider).value?.isAvailable ?? false;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => context.go(Routes.insights),
          icon: const Icon(SvIcons.back),
          tooltip: 'Back',
        ),
        title: const Text('Ask'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(SvSpacing.md),
                children: [
                  SvNotice(
                    message: aiAvailable
                        ? 'Answers are written on this iPhone from your schedule and recorded '
                              'history. The assistant can read; it cannot change anything.'
                        : 'Answers come from your schedule and recorded history. The assistant '
                              'can read; it cannot change anything.',
                  ),
                  const SizedBox(height: SvSpacing.md),
                  if (_messages.isEmpty)
                    Wrap(
                      spacing: SvSpacing.sm,
                      runSpacing: SvSpacing.sm,
                      children: [
                        for (final question in DeterministicInsights.quickQuestions)
                          ActionChip(label: Text(question), onPressed: () => _ask(question)),
                      ],
                    ),
                  for (final message in _messages) _Bubble(message: message),
                  if (_thinking)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: SvSpacing.sm),
                      child: Text(
                        'Thinking…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SvSpacing.md, 0, SvSpacing.md, SvSpacing.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 300,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _ask,
                      decoration: const InputDecoration(
                        hintText: 'Ask about your routine',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: SvSpacing.sm),
                  IconButton.filled(
                    onPressed: _thinking ? null : () => _ask(_input.text),
                    icon: const Icon(SvIcons.send),
                    tooltip: 'Send',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final _Message message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isUser = message.author == _Author.user;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: SvSpacing.xs),
        padding: const EdgeInsets.symmetric(horizontal: SvSpacing.md, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        decoration: BoxDecoration(
          color: isUser ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(SvSpacing.radius),
        ),
        child: Semantics(
          label: isUser ? 'You asked' : 'Answer',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message.text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: isUser
                      ? theme.colorScheme.onPrimaryContainer
                      : theme.colorScheme.onSurface,
                ),
              ),
              if (message.generated)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Apple Intelligence, on device',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
