import 'package:flutter/foundation.dart';

/// MSC3381 unstable & stable Matrix poll event types.
const String kPollStartEventType = 'org.matrix.msc3381.poll.start';
const String kPollStartStableEventType = 'm.poll.start';
const String kPollResponseEventType = 'org.matrix.msc3381.poll.response';
const String kPollResponseStableEventType = 'm.poll.response';
const String kPollEndEventType = 'org.matrix.msc3381.poll.end';
const String kPollEndStableEventType = 'm.poll.end';

const String kMsc1767TextKey = 'org.matrix.msc1767.text';
const String kStableTextKey = 'm.text';

/// Visibility mode of a Matrix MSC3381 poll.
enum PollKind {
  disclosed(
    unstableWire: 'org.matrix.msc3381.poll.disclosed',
    stableWire: 'm.poll.disclosed',
  ),
  undisclosed(
    unstableWire: 'org.matrix.msc3381.poll.undisclosed',
    stableWire: 'm.poll.undisclosed',
  );

  const PollKind({
    required this.unstableWire,
    required this.stableWire,
  });

  final String unstableWire;
  final String stableWire;

  String wireValue({bool unstable = true}) =>
      unstable ? unstableWire : stableWire;

  static PollKind fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    if (normalized == 'org.matrix.msc3381.poll.undisclosed' ||
        normalized == 'm.poll.undisclosed' ||
        normalized == 'undisclosed') {
      return PollKind.undisclosed;
    }
    return PollKind.disclosed;
  }
}

/// A single answer option inside an MSC3381 poll.
@immutable
class PollOption {
  const PollOption({
    required this.id,
    required this.text,
  });

  final String id;
  final String text;

  Map<String, dynamic> toMatrixJson({bool unstable = true}) => <String, dynamic>{
        'id': id,
        unstable ? kMsc1767TextKey : kStableTextKey: text,
      };

  static PollOption? fromMatrixJson(Map<String, dynamic> json) {
    final id = (json['id'] as String?)?.trim() ?? '';
    final text = _extractTextField(json).trim();
    if (id.isEmpty || text.isEmpty) return null;
    return PollOption(id: id, text: text);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PollOption && id == other.id && text == other.text;

  @override
  int get hashCode => Object.hash(id, text);
}

/// Payload of a `m.poll.start` / `org.matrix.msc3381.poll.start` event.
@immutable
class PollStartContent {
  PollStartContent({
    required this.eventId,
    required this.senderId,
    required this.timestampMs,
    required this.question,
    required List<PollOption> options,
    this.roomId,
    this.kind = PollKind.disclosed,
    int maxSelections = 1,
  })  : options = List<PollOption>.unmodifiable(options),
        maxSelections = maxSelections < 1 ? 1 : maxSelections;

  final String eventId;
  final String? roomId;
  final String senderId;
  final int timestampMs;
  final String question;
  final List<PollOption> options;
  final PollKind kind;
  final int maxSelections;

  /// Plain fallback text per MSC3381 / MSC1767 for non-poll clients.
  String buildFallbackText() {
    final buf = StringBuffer(question);
    for (var i = 0; i < options.length; i++) {
      buf.write('\n${i + 1}. ${options[i].text}');
    }
    return buf.toString();
  }

  /// Serializes to exact Matrix MSC3381 `m.poll.start` /
  /// `org.matrix.msc3381.poll.start` event content.
  Map<String, dynamic> toMatrixJson({bool unstable = true}) {
    final pollKey = unstable ? kPollStartEventType : kPollStartStableEventType;
    final textKey = unstable ? kMsc1767TextKey : kStableTextKey;
    return <String, dynamic>{
      pollKey: <String, dynamic>{
        'question': <String, dynamic>{
          textKey: question,
          'body': question,
          'msgtype': 'm.text',
        },
        'kind': kind.wireValue(unstable: unstable),
        'max_selections': maxSelections,
        'answers': options
            .map((o) => o.toMatrixJson(unstable: unstable))
            .toList(growable: false),
      },
      textKey: buildFallbackText(),
    };
  }

  /// Parses either unstable (`org.matrix.msc3381.poll.start`) or stable
  /// (`m.poll.start`) Matrix event content.
  static PollStartContent? fromMatrixJson(
    Map<String, dynamic> content, {
    required String eventId,
    required String senderId,
    required int timestampMs,
    String? roomId,
  }) {
    final rawPoll = content[kPollStartEventType] ?? content[kPollStartStableEventType];
    if (rawPoll is! Map) return null;
    final poll = Map<String, dynamic>.from(rawPoll);

    final rawQuestion = poll['question'];
    final question = rawQuestion is Map
        ? _extractTextField(Map<String, dynamic>.from(rawQuestion)).trim()
        : (rawQuestion is String ? rawQuestion.trim() : '');
    if (question.isEmpty) return null;

    final rawAnswers = poll['answers'];
    if (rawAnswers is! List) return null;

    final seenIds = <String>{};
    final options = <PollOption>[];
    for (final item in rawAnswers) {
      if (item is! Map) continue;
      final parsed = PollOption.fromMatrixJson(Map<String, dynamic>.from(item));
      if (parsed != null && seenIds.add(parsed.id)) {
        options.add(parsed);
      }
    }
    if (options.isEmpty) return null;

    final rawMax = poll['max_selections'];
    final maxSelections = rawMax is int
        ? (rawMax < 1 ? 1 : rawMax)
        : (rawMax is num ? (rawMax.toInt() < 1 ? 1 : rawMax.toInt()) : 1);

    return PollStartContent(
      eventId: eventId,
      roomId: roomId,
      senderId: senderId,
      timestampMs: timestampMs,
      question: question,
      options: options,
      kind: PollKind.fromWire(poll['kind'] as String?),
      maxSelections: maxSelections,
    );
  }
}

/// A user's `m.poll.response` / `org.matrix.msc3381.poll.response` event.
@immutable
class PollVoteEvent {
  PollVoteEvent({
    required this.eventId,
    required this.pollStartEventId,
    required this.senderId,
    required this.timestampMs,
    required List<String> answerIds,
  }) : answerIds = List<String>.unmodifiable(answerIds);

  final String eventId;
  final String pollStartEventId;
  final String senderId;
  final int timestampMs;

  /// Chosen option IDs. Empty list retracts the user's vote.
  final List<String> answerIds;

  Map<String, dynamic> toMatrixJson({bool unstable = true}) {
    final key =
        unstable ? kPollResponseEventType : kPollResponseStableEventType;
    return <String, dynamic>{
      'm.relates_to': <String, dynamic>{
        'rel_type': 'm.reference',
        'event_id': pollStartEventId,
      },
      key: <String, dynamic>{
        'answers': List<String>.of(answerIds),
      },
    };
  }

  static PollVoteEvent? fromMatrixJson(
    Map<String, dynamic> content, {
    required String eventId,
    required String senderId,
    required int timestampMs,
  }) {
    final relatesTo = content['m.relates_to'];
    if (relatesTo is! Map) return null;
    final relMap = Map<String, dynamic>.from(relatesTo);
    final pollStartEventId = (relMap['event_id'] as String?)?.trim() ?? '';
    if (pollStartEventId.isEmpty) return null;

    final rawResponse =
        content[kPollResponseEventType] ?? content[kPollResponseStableEventType];
    if (rawResponse is! Map) return null;
    final responseMap = Map<String, dynamic>.from(rawResponse);
    final rawAnswers = responseMap['answers'];
    final answers = <String>[];
    if (rawAnswers is List) {
      for (final a in rawAnswers) {
        if (a is String && a.trim().isNotEmpty) {
          answers.add(a.trim());
        }
      }
    }

    return PollVoteEvent(
      eventId: eventId,
      pollStartEventId: pollStartEventId,
      senderId: senderId,
      timestampMs: timestampMs,
      answerIds: answers,
    );
  }
}

/// A `m.poll.end` / `org.matrix.msc3381.poll.end` event closing a poll.
@immutable
class PollEndEvent {
  const PollEndEvent({
    required this.eventId,
    required this.pollStartEventId,
    required this.senderId,
    required this.timestampMs,
    this.text,
  });

  final String eventId;
  final String pollStartEventId;
  final String senderId;
  final int timestampMs;
  final String? text;

  Map<String, dynamic> toMatrixJson({bool unstable = true}) {
    final key = unstable ? kPollEndEventType : kPollEndStableEventType;
    final textKey = unstable ? kMsc1767TextKey : kStableTextKey;
    return <String, dynamic>{
      'm.relates_to': <String, dynamic>{
        'rel_type': 'm.reference',
        'event_id': pollStartEventId,
      },
      key: <String, dynamic>{},
      textKey: (text != null && text!.trim().isNotEmpty)
          ? text!.trim()
          : 'Poll ended.',
    };
  }

  static PollEndEvent? fromMatrixJson(
    Map<String, dynamic> content, {
    required String eventId,
    required String senderId,
    required int timestampMs,
  }) {
    final relatesTo = content['m.relates_to'];
    if (relatesTo is! Map) return null;
    final relMap = Map<String, dynamic>.from(relatesTo);
    final pollStartEventId = (relMap['event_id'] as String?)?.trim() ?? '';
    if (pollStartEventId.isEmpty) return null;

    final hasEndPayload = content.containsKey(kPollEndEventType) ||
        content.containsKey(kPollEndStableEventType);
    if (!hasEndPayload) return null;

    final text = _extractTextField(content).trim();
    return PollEndEvent(
      eventId: eventId,
      pollStartEventId: pollStartEventId,
      senderId: senderId,
      timestampMs: timestampMs,
      text: text.isEmpty ? null : text,
    );
  }
}

/// Aggregated tally for a single poll option.
@immutable
class PollOptionTally {
  const PollOptionTally({
    required this.option,
    required this.voteCount,
    required this.percentage,
    required this.isSelectedBySelf,
    required this.isWinner,
  });

  final PollOption option;

  /// Exact vote count when results are visible, or `null` while an
  /// [PollKind.undisclosed] poll is still open.
  final int? voteCount;

  /// Percentage `0.0..100.0` when results are visible, or `null` while hidden.
  final double? percentage;

  /// True when the current user actively selected this option.
  final bool isSelectedBySelf;

  /// True when the poll is closed and this option has the highest vote count
  /// (and at least 1 vote).
  final bool isWinner;
}

/// Immutable aggregated state of a poll computed by [aggregatePollState].
@immutable
class PollState {
  PollState({
    required this.start,
    required this.isClosed,
    required this.resultsVisible,
    required this.totalVoters,
    required this.totalVotes,
    required Set<String> selfSelectedOptionIds,
    required List<PollOptionTally> tallies,
    this.closedAtMs,
    this.closedBy,
  })  : selfSelectedOptionIds = Set<String>.unmodifiable(selfSelectedOptionIds),
        tallies = List<PollOptionTally>.unmodifiable(tallies);

  final PollStartContent start;
  final bool isClosed;
  final int? closedAtMs;
  final String? closedBy;

  /// True when per-option counts & percentages may be displayed.
  /// Always true for [PollKind.disclosed] and for any closed poll; false for
  /// open [PollKind.undisclosed] polls.
  final bool resultsVisible;

  /// Count of unique users with at least one active valid selection.
  final int totalVoters;

  /// Total active option selections across all voters.
  final int totalVotes;

  /// Current user's active selected option IDs (always visible to self).
  final Set<String> selfSelectedOptionIds;

  /// Tallies in the exact order of [start.options].
  final List<PollOptionTally> tallies;
}

/// Alias matching callers expecting `PollTally`.
typedef PollTally = PollState;

/// Pure MSC3381 poll state aggregator.
///
/// Rules:
/// - Earliest matching [PollEndEvent] (optionally filtered by [canEndPoll])
///   closes the poll at `closedAtMs`.
/// - Responses targeting a different poll or with `timestampMs > closedAtMs`
///   are ignored.
/// - For each user, only their **latest** response (by `timestampMs`, breaking
///   ties by later list position) takes effect.
/// - Empty `answerIds` retracts the user's vote.
/// - Invalid answer IDs are discarded; duplicate IDs are deduplicated; at most
///   `start.maxSelections` answers per user are counted.
/// - [PollKind.undisclosed] hides per-option counts & percentages (`null`)
///   until `isClosed == true`, while still exposing `selfSelectedOptionIds`,
///   `totalVoters`, and `totalVotes`.
PollState aggregatePollState(
  PollStartContent start,
  List<PollVoteEvent> responses,
  List<PollEndEvent> ends, {
  String? selfUserId,
  bool Function(String userId)? canEndPoll,
}) {
  // 1. Determine earliest valid end event for this poll.
  PollEndEvent? closingEnd;
  for (final end in ends) {
    if (end.pollStartEventId != start.eventId) continue;
    if (canEndPoll != null && !canEndPoll(end.senderId)) continue;
    if (closingEnd == null ||
        end.timestampMs < closingEnd.timestampMs ||
        (end.timestampMs == closingEnd.timestampMs &&
            end.eventId.compareTo(closingEnd.eventId) < 0)) {
      closingEnd = end;
    }
  }

  final isClosed = closingEnd != null;
  final closedAtMs = closingEnd?.timestampMs;

  // 2. Keep each user's latest valid response before closedAtMs.
  final latestByUser = <String, ({int index, PollVoteEvent event})>{};
  for (var i = 0; i < responses.length; i++) {
    final vote = responses[i];
    if (vote.pollStartEventId != start.eventId) continue;
    if (vote.senderId.trim().isEmpty) continue;
    if (closedAtMs != null && vote.timestampMs > closedAtMs) continue;

    final existing = latestByUser[vote.senderId];
    if (existing == null ||
        vote.timestampMs > existing.event.timestampMs ||
        (vote.timestampMs == existing.event.timestampMs &&
            i > existing.index)) {
      latestByUser[vote.senderId] = (index: i, event: vote);
    }
  }

  // 3. Sanitize & cap each user's active selections to start.maxSelections.
  final validOptionIds = start.options.map((o) => o.id).toSet();
  final countsByOption = <String, int>{
    for (final opt in start.options) opt.id: 0,
  };

  var totalVoters = 0;
  var totalVotes = 0;
  var selfSelections = <String>{};

  for (final entry in latestByUser.entries) {
    final userId = entry.key;
    final rawAnswers = entry.value.event.answerIds;

    final activeForUser = <String>[];
    final seenForUser = <String>{};
    for (final answerId in rawAnswers) {
      if (!validOptionIds.contains(answerId)) continue;
      if (!seenForUser.add(answerId)) continue;
      activeForUser.add(answerId);
      if (activeForUser.length >= start.maxSelections) break;
    }

    if (userId == selfUserId) {
      selfSelections = activeForUser.toSet();
    }

    if (activeForUser.isNotEmpty) {
      totalVoters++;
      for (final optionId in activeForUser) {
        countsByOption[optionId] = (countsByOption[optionId] ?? 0) + 1;
        totalVotes++;
      }
    }
  }

  // 4. Build per-option tallies respecting disclosed/undisclosed visibility.
  final resultsVisible = start.kind == PollKind.disclosed || isClosed;
  var maxVotes = 0;
  if (resultsVisible) {
    for (final count in countsByOption.values) {
      if (count > maxVotes) maxVotes = count;
    }
  }

  final tallies = <PollOptionTally>[
    for (final opt in start.options)
      () {
        final rawCount = countsByOption[opt.id] ?? 0;
        final pct = totalVotes == 0 ? 0.0 : (rawCount / totalVotes) * 100.0;
        return PollOptionTally(
          option: opt,
          voteCount: resultsVisible ? rawCount : null,
          percentage: resultsVisible ? pct : null,
          isSelectedBySelf: selfSelections.contains(opt.id),
          isWinner:
              isClosed && resultsVisible && maxVotes > 0 && rawCount == maxVotes,
        );
      }(),
  ];

  return PollState(
    start: start,
    isClosed: isClosed,
    closedAtMs: closedAtMs,
    closedBy: closingEnd?.senderId,
    resultsVisible: resultsVisible,
    totalVoters: totalVoters,
    totalVotes: totalVotes,
    selfSelectedOptionIds: selfSelections,
    tallies: tallies,
  );
}

String _extractTextField(Map<String, dynamic> map) {
  final msc = map[kMsc1767TextKey];
  if (msc is String && msc.isNotEmpty) return msc;
  final stable = map[kStableTextKey];
  if (stable is String && stable.isNotEmpty) return stable;
  final body = map['body'];
  if (body is String && body.isNotEmpty) return body;
  return '';
}
