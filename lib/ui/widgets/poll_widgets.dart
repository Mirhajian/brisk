import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/text_direction.dart';
import '../../services/poll_models.dart';
import '../design/design_system.dart';

/// Result returned when the user submits [CreatePollDialog].
@immutable
class CreatePollResult {
  CreatePollResult({
    required this.question,
    required List<String> options,
    required this.kind,
    this.maxSelections = 1,
  }) : options = List<String>.unmodifiable(options);

  final String question;
  final List<String> options;
  final PollKind kind;
  final int maxSelections;
}

/// Shows [CreatePollDialog] with Brisk's solid elevated surface (zero blur).
Future<CreatePollResult?> showCreatePollDialog(
  BuildContext context, {
  bool isPersian = false,
}) {
  return showDialog<CreatePollResult>(
    context: context,
    barrierColor: context.briskColors.scrim,
    builder: (_) => CreatePollDialog(isPersian: isPersian),
  );
}

/// Dialog for composing an MSC3381 poll (question + 2..10 options +
/// disclosed/undisclosed results toggle).
///
/// Supports EN/FA + RTL with Persian digits and uses zero `BackdropFilter`.
class CreatePollDialog extends StatefulWidget {
  const CreatePollDialog({
    super.key,
    this.isPersian = false,
  });

  static const int minOptions = 2;
  static const int maxOptions = 10;

  final bool isPersian;

  @override
  State<CreatePollDialog> createState() => _CreatePollDialogState();
}

class _CreatePollDialogState extends State<CreatePollDialog> {
  final TextEditingController _questionController = TextEditingController();
  final List<TextEditingController> _optionControllers =
      <TextEditingController>[
    TextEditingController(),
    TextEditingController(),
  ];

  PollKind _kind = PollKind.disclosed;
  bool _allowMultiple = false;
  String? _validationError;

  @override
  void dispose() {
    _questionController.dispose();
    for (final c in _optionControllers) {
      c.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    if (_optionControllers.length >= CreatePollDialog.maxOptions) return;
    setState(() {
      _optionControllers.add(TextEditingController());
      _validationError = null;
    });
  }

  void _removeOption(int index) {
    if (_optionControllers.length <= CreatePollDialog.minOptions) return;
    setState(() {
      final removed = _optionControllers.removeAt(index);
      removed.dispose();
      _validationError = null;
    });
  }

  void _submit() {
    final question = _questionController.text.trim();
    final options = _optionControllers
        .map((c) => c.text.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    if (question.isEmpty) {
      setState(() {
        _validationError = widget.isPersian
            ? 'لطفاً پرسش نظرسنجی را بنویسید.'
            : 'Please enter a poll question.';
      });
      return;
    }

    if (options.length < CreatePollDialog.minOptions) {
      setState(() {
        _validationError = widget.isPersian
            ? 'حداقل ۲ گزینه غیرخالی وارد کنید.'
            : 'Please enter at least 2 options.';
      });
      return;
    }

    final maxSelections = _allowMultiple ? options.length : 1;
    Navigator.of(context).pop(
      CreatePollResult(
        question: question,
        options: options,
        kind: _kind,
        maxSelections: maxSelections,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = widget.isPersian;

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.all(BriskSpacing.sp16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
              child: Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                decoration: BoxDecoration(
                  color: c.elevated,
                  borderRadius: BriskRadius.lg,
                  border: Border.all(color: c.borderSubtle),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: c.brandSubtle,
                            borderRadius: BriskRadius.sm,
                            border: Border.all(color: c.borderSelected),
                          ),
                          child: Icon(
                            LucideIcons.chartBar,
                            size: 17,
                            color: c.brandPrimary,
                          ),
                        ),
                        const SizedBox(width: BriskSpacing.sp12),
                        Expanded(
                          child: Text(
                            fa ? 'ساخت نظرسنجی' : 'Create poll',
                            style: BriskType.sectionTitle(
                              isPersian: fa,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: fa ? 'بستن' : 'Close',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: Icon(
                            LucideIcons.x,
                            size: 18,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: BriskSpacing.sp12),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              fa ? 'پرسش' : 'Question',
                              style: BriskType.labelStrong(
                                isPersian: fa,
                                color: c.textSecondary,
                              ),
                            ),
                            const SizedBox(height: BriskSpacing.sp4),
                            TextField(
                              key: const ValueKey<String>('poll-question-input'),
                              controller: _questionController,
                              maxLines: 2,
                              minLines: 1,
                              style: BriskType.bodyCompact(
                                isPersian: fa,
                                color: c.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: fa
                                    ? 'سؤال خود را بپرسید…'
                                    : 'Ask a question…',
                              ),
                              onChanged: (_) {
                                if (_validationError != null) {
                                  setState(() => _validationError = null);
                                }
                              },
                            ),
                            const SizedBox(height: BriskSpacing.sp16),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    fa ? 'گزینه‌ها' : 'Options',
                                    style: BriskType.labelStrong(
                                      isPersian: fa,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                ),
                                Text(
                                  BriskDigits.localize(
                                    '${_optionControllers.length}/${CreatePollDialog.maxOptions}',
                                    isPersian: fa,
                                  ),
                                  style: BriskType.micro(
                                    isPersian: fa,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: BriskSpacing.sp8),
                            for (var i = 0; i < _optionControllers.length; i++) ...[
                              if (i > 0)
                                const SizedBox(height: BriskSpacing.sp8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      key: ValueKey<String>(
                                        'poll-option-input-$i',
                                      ),
                                      controller: _optionControllers[i],
                                      style: BriskType.bodyCompact(
                                        isPersian: fa,
                                        color: c.textPrimary,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: BriskDigits.localize(
                                          fa
                                              ? 'گزینه ${i + 1}'
                                              : 'Option ${i + 1}',
                                          isPersian: fa,
                                        ),
                                      ),
                                      onChanged: (_) {
                                        if (_validationError != null) {
                                          setState(
                                            () => _validationError = null,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                  if (_optionControllers.length >
                                      CreatePollDialog.minOptions) ...[
                                    const SizedBox(width: BriskSpacing.sp4),
                                    IconButton(
                                      key: ValueKey<String>(
                                        'poll-remove-option-$i',
                                      ),
                                      tooltip: fa ? 'حذف گزینه' : 'Remove option',
                                      onPressed: () => _removeOption(i),
                                      icon: Icon(
                                        LucideIcons.minusCircle,
                                        size: 18,
                                        color: c.textMuted,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                            if (_optionControllers.length <
                                CreatePollDialog.maxOptions) ...[
                              const SizedBox(height: BriskSpacing.sp8),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: BriskButton(
                                  key: const ValueKey<String>('poll-add-option'),
                                  label: fa ? 'افزودن گزینه' : 'Add option',
                                  leadingIcon: LucideIcons.plus,
                                  variant: BriskButtonVariant.ghost,
                                  compact: true,
                                  isPersian: fa,
                                  onPressed: _addOption,
                                ),
                              ),
                            ],
                            const SizedBox(height: BriskSpacing.sp12),
                            Divider(color: c.borderSubtle),
                            const SizedBox(height: BriskSpacing.sp8),
                            _PollSettingRow(
                              key: const ValueKey<String>('poll-kind-toggle'),
                              title: fa
                                  ? 'مخفی کردن نتایج تا پایان'
                                  : 'Hide results until poll ends',
                              subtitle: _kind == PollKind.undisclosed
                                  ? (fa
                                      ? 'نتایج فقط پس از بستن نظرسنجی نمایش داده می‌شود'
                                      : 'Undisclosed — breakdown stays hidden until ended')
                                  : (fa
                                      ? 'نتایج زنده هنگام رأی‌گیری نمایش داده می‌شود'
                                      : 'Disclosed — everyone sees live results'),
                              value: _kind == PollKind.undisclosed,
                              isPersian: fa,
                              onChanged: (hide) {
                                setState(() {
                                  _kind = hide
                                      ? PollKind.undisclosed
                                      : PollKind.disclosed;
                                });
                              },
                            ),
                            const SizedBox(height: BriskSpacing.sp4),
                            _PollSettingRow(
                              key: const ValueKey<String>(
                                'poll-multiselect-toggle',
                              ),
                              title: fa
                                  ? 'امکان انتخاب چند گزینه'
                                  : 'Allow multiple choices',
                              subtitle: _allowMultiple
                                  ? (fa
                                      ? 'هر نفر می‌تواند چند گزینه انتخاب کند'
                                      : 'Voters can pick more than one option')
                                  : (fa
                                      ? 'هر نفر یک گزینه انتخاب می‌کند'
                                      : 'Single choice per voter'),
                              value: _allowMultiple,
                              isPersian: fa,
                              onChanged: (v) {
                                setState(() => _allowMultiple = v);
                              },
                            ),
                            if (_validationError != null) ...[
                              const SizedBox(height: BriskSpacing.sp8),
                              Container(
                                key: const ValueKey<String>(
                                  'poll-validation-error',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: BriskSpacing.sp12,
                                  vertical: BriskSpacing.sp8,
                                ),
                                decoration: BoxDecoration(
                                  color: c.statusDangerSubtle,
                                  borderRadius: BriskRadius.sm,
                                  border: Border.all(
                                    color: c.statusDangerBorder,
                                  ),
                                ),
                                child: Text(
                                  _validationError!,
                                  style: BriskType.caption(
                                    isPersian: fa,
                                    color: c.statusDangerText,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: BriskSpacing.sp16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        BriskButton(
                          key: const ValueKey<String>('poll-cancel-button'),
                          label: fa ? 'لغو' : 'Cancel',
                          variant: BriskButtonVariant.secondary,
                          compact: true,
                          isPersian: fa,
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        BriskButton(
                          key: const ValueKey<String>('poll-submit-button'),
                          label: fa ? 'ایجاد نظرسنجی' : 'Create poll',
                          variant: BriskButtonVariant.primary,
                          compact: true,
                          isPersian: fa,
                          onPressed: _submit,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PollSettingRow extends StatelessWidget {
  const _PollSettingRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.isPersian,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool isPersian;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    return InkWell(
      borderRadius: BriskRadius.sm,
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: BriskSpacing.sp4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: BriskType.labelStrong(
                      isPersian: isPersian,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: BriskType.caption(
                      isPersian: isPersian,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: BriskSpacing.sp8),
            Switch(
              value: value,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive inline MSC3381 poll card rendered inside timeline message bubbles.
///
/// Shows question, selectable option rows with live fill progress bar, localized
/// vote counts & percentages (Persian digits in FA), checkmark on user's chosen
/// option, `"Final results"` badge when ended, and `"End poll"` button for
/// creator/moderator. Zero `BackdropFilter`.
class BriskPollBubble extends StatelessWidget {
  const BriskPollBubble({
    super.key,
    required this.state,
    this.isOutgoing = false,
    this.isPersian = false,
    this.canEndPoll = false,
    this.onVote,
    this.onEndPoll,
  });

  final PollState state;
  final bool isOutgoing;
  final bool isPersian;
  final bool canEndPoll;

  /// Invoked with the updated list of selected option IDs when the user taps
  /// an option on an open poll.
  final ValueChanged<List<String>>? onVote;

  /// Invoked when creator/moderator taps `"End poll"`.
  final VoidCallback? onEndPoll;

  void _handleOptionTap(PollOption option) {
    if (state.isClosed || onVote == null) return;
    final current = state.selfSelectedOptionIds;
    final maxSel = state.start.maxSelections;

    if (maxSel <= 1) {
      if (current.contains(option.id)) {
        // Tapping current choice retracts vote.
        onVote!(const <String>[]);
      } else {
        onVote!(<String>[option.id]);
      }
      return;
    }

    final next = List<String>.of(current);
    if (next.contains(option.id)) {
      next.remove(option.id);
    } else if (next.length < maxSel) {
      next.add(option.id);
    } else {
      return;
    }
    onVote!(next);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.briskColors;
    final fa = isPersian;

    final primaryText = isOutgoing ? c.bubbleOutgoingText : c.textPrimary;
    final secondaryText = isOutgoing ? c.bubbleOutgoingMeta : c.textSecondary;
    final accentColor = isOutgoing ? c.bubbleOutgoingRead : c.brandPrimary;
    final optionBg = isOutgoing ? c.bubbleOutgoingQuoteBg : c.surface2;
    final optionBorder = isOutgoing
        ? c.bubbleOutgoingQuoteBorder
        : c.borderSubtle;
    final barFill = isOutgoing
        ? c.bubbleOutgoingRead.withValues(alpha: 0.22)
        : c.brandSubtle;

    final questionDir = fa
        ? TextDirection.rtl
        : BidiDetector.detect(
            state.start.question,
            fallback: TextDirection.ltr,
          );

    final votesText = _formatVotesSummary(state.totalVotes, isPersian: fa);

    return Directionality(
      textDirection: fa ? TextDirection.rtl : TextDirection.ltr,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    LucideIcons.chartBar,
                    size: 16,
                    color: accentColor,
                  ),
                ),
                const SizedBox(width: BriskSpacing.sp8),
                Expanded(
                  child: Text(
                    state.start.question,
                    textDirection: questionDir,
                    style: BriskType.sectionTitle(
                      isPersian: fa,
                      color: primaryText,
                    ),
                  ),
                ),
              ],
            ),
            if (state.isClosed || !state.resultsVisible) ...[
              const SizedBox(height: BriskSpacing.sp4),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  key: ValueKey<String>(
                    state.isClosed
                        ? 'poll-final-results-badge'
                        : 'poll-undisclosed-badge',
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: BriskSpacing.sp8,
                    vertical: BriskSpacing.sp2,
                  ),
                  decoration: BoxDecoration(
                    color: isOutgoing ? c.bubbleOutgoingQuoteBg : c.surface2,
                    borderRadius: BriskRadius.full,
                    border: Border.all(color: optionBorder),
                  ),
                  child: Text(
                    state.isClosed
                        ? (fa ? 'نتایج نهایی' : 'Final results')
                        : (fa
                            ? 'نتایج تا پایان مخفی است'
                            : 'Results hidden until ended'),
                    style: BriskType.micro(
                      isPersian: fa,
                      color: secondaryText,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: BriskSpacing.sp12),
            for (var i = 0; i < state.tallies.length; i++) ...[
              if (i > 0) const SizedBox(height: BriskSpacing.sp8),
              _PollOptionRow(
                tally: state.tallies[i],
                isClosed: state.isClosed,
                resultsVisible: state.resultsVisible,
                isPersian: fa,
                primaryText: primaryText,
                secondaryText: secondaryText,
                accentColor: accentColor,
                optionBg: optionBg,
                optionBorder: optionBorder,
                barFill: barFill,
                onTap: (!state.isClosed && onVote != null)
                    ? () => _handleOptionTap(state.tallies[i].option)
                    : null,
              ),
            ],
            const SizedBox(height: BriskSpacing.sp12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    votesText,
                    key: const ValueKey<String>('poll-total-votes'),
                    style: BriskType.caption(
                      isPersian: fa,
                      color: secondaryText,
                      tabular: true,
                    ),
                  ),
                ),
                if (canEndPoll && !state.isClosed && onEndPoll != null)
                  BriskButton(
                    key: const ValueKey<String>('poll-end-button'),
                    label: fa ? 'پایان نظرسنجی' : 'End poll',
                    variant: BriskButtonVariant.secondary,
                    compact: true,
                    isPersian: fa,
                    onPressed: onEndPoll,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _formatVotesSummary(int totalVotes, {required bool isPersian}) {
    if (isPersian) {
      return BriskDigits.localize('$totalVotes رأی', isPersian: true);
    }
    return totalVotes == 1 ? '1 vote' : '$totalVotes votes';
  }
}

class _PollOptionRow extends StatelessWidget {
  const _PollOptionRow({
    required this.tally,
    required this.isClosed,
    required this.resultsVisible,
    required this.isPersian,
    required this.primaryText,
    required this.secondaryText,
    required this.accentColor,
    required this.optionBg,
    required this.optionBorder,
    required this.barFill,
    required this.onTap,
  });

  final PollOptionTally tally;
  final bool isClosed;
  final bool resultsVisible;
  final bool isPersian;
  final Color primaryText;
  final Color secondaryText;
  final Color accentColor;
  final Color optionBg;
  final Color optionBorder;
  final Color barFill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pct = (tally.percentage ?? 0.0).clamp(0.0, 100.0);
    final fraction = resultsVisible ? (pct / 100.0) : 0.0;
    final highlighted = tally.isSelectedBySelf || tally.isWinner;

    final String? statsLabel;
    if (resultsVisible && tally.voteCount != null) {
      final roundedPct = pct.round();
      final raw = isPersian
          ? '${tally.voteCount} ($roundedPct٪)'
          : '${tally.voteCount} ($roundedPct%)';
      statsLabel = BriskDigits.localize(raw, isPersian: isPersian);
    } else {
      statsLabel = null;
    }

    return Semantics(
      button: onTap != null,
      selected: tally.isSelectedBySelf,
      label: statsLabel != null
          ? '${tally.option.text}, $statsLabel'
          : tally.option.text,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('poll-option-${tally.option.id}'),
          borderRadius: BriskRadius.sm,
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BriskRadius.sm,
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              decoration: BoxDecoration(
                color: optionBg,
                borderRadius: BriskRadius.sm,
                border: Border.all(
                  color: highlighted ? accentColor : optionBorder,
                  width: highlighted ? 1.5 : 1.0,
                ),
              ),
              child: Stack(
                children: [
                  if (resultsVisible && fraction > 0)
                    Positioned.fill(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FractionallySizedBox(
                          key: ValueKey<String>(
                            'poll-option-bar-${tally.option.id}',
                          ),
                          widthFactor: fraction,
                          heightFactor: 1.0,
                          child: ColoredBox(color: barFill),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BriskSpacing.sp12,
                      vertical: BriskSpacing.sp8,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: tally.isSelectedBySelf
                                ? accentColor
                                : Colors.transparent,
                            border: Border.all(
                              color: tally.isSelectedBySelf
                                  ? accentColor
                                  : secondaryText,
                              width: 1.5,
                            ),
                          ),
                          child: tally.isSelectedBySelf
                              ? Icon(
                                  LucideIcons.check,
                                  key: ValueKey<String>(
                                    'poll-option-check-${tally.option.id}',
                                  ),
                                  size: 12,
                                  color: context.briskColors.brandOnPrimary,
                                )
                              : null,
                        ),
                        const SizedBox(width: BriskSpacing.sp8),
                        Expanded(
                          child: Text(
                            tally.option.text,
                            style: BriskType.bodyCompact(
                              isPersian: isPersian,
                              color: primaryText,
                              weight: highlighted
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (statsLabel != null) ...[
                          const SizedBox(width: BriskSpacing.sp8),
                          Text(
                            statsLabel,
                            key: ValueKey<String>(
                              'poll-option-stats-${tally.option.id}',
                            ),
                            style: BriskType.caption(
                              isPersian: isPersian,
                              color: highlighted ? primaryText : secondaryText,
                              weight: FontWeight.w600,
                              tabular: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
