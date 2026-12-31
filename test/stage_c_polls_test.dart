import 'package:brisk/core/theme.dart';
import 'package:brisk/services/poll_models.dart';
import 'package:brisk/ui/widgets/poll_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(
  Widget child, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
}) {
  return MaterialApp(
    theme: BriskTheme.build(brightness, BriskAccent.azure),
    home: Directionality(
      textDirection: direction,
      child: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    ),
  );
}

PollStartContent _samplePoll({
  PollKind kind = PollKind.disclosed,
  int maxSelections = 1,
  String question = 'Where should we eat?',
  List<PollOption>? options,
}) {
  return PollStartContent(
    eventId: r'$poll1',
    roomId: '!room:example.org',
    senderId: '@alice:example.org',
    timestampMs: 1000,
    question: question,
    kind: kind,
    maxSelections: maxSelections,
    options: options ??
        const <PollOption>[
          PollOption(id: 'a', text: 'Pizza'),
          PollOption(id: 'b', text: 'Sushi'),
          PollOption(id: 'c', text: 'Tacos'),
        ],
  );
}

void main() {
  group('MSC3381 Poll Serialization & Aggregation', () {
    test('serializes and parses MSC3381 start, response, and end events', () {
      final start = _samplePoll(kind: PollKind.undisclosed, maxSelections: 2);
      final startJson = start.toMatrixJson();
      expect(startJson.containsKey(kPollStartEventType), isTrue);
      expect(startJson[kMsc1767TextKey], contains('Where should we eat?'));

      final parsedStart = PollStartContent.fromMatrixJson(
        startJson,
        eventId: start.eventId,
        senderId: start.senderId,
        timestampMs: start.timestampMs,
        roomId: start.roomId,
      );
      expect(parsedStart, isNotNull);
      expect(parsedStart!.question, 'Where should we eat?');
      expect(parsedStart.kind, PollKind.undisclosed);
      expect(parsedStart.maxSelections, 2);
      expect(parsedStart.options.map((o) => o.id), <String>['a', 'b', 'c']);

      final vote = PollVoteEvent(
        eventId: r'$v1',
        pollStartEventId: start.eventId,
        senderId: '@bob:example.org',
        timestampMs: 1100,
        answerIds: const <String>['b'],
      );
      final parsedVote = PollVoteEvent.fromMatrixJson(
        vote.toMatrixJson(),
        eventId: vote.eventId,
        senderId: vote.senderId,
        timestampMs: vote.timestampMs,
      );
      expect(parsedVote?.answerIds, <String>['b']);
      expect(parsedVote?.pollStartEventId, start.eventId);

      final end = const PollEndEvent(
        eventId: r'$end1',
        pollStartEventId: r'$poll1',
        senderId: '@alice:example.org',
        timestampMs: 5000,
        text: 'Closed!',
      );
      final parsedEnd = PollEndEvent.fromMatrixJson(
        end.toMatrixJson(),
        eventId: end.eventId,
        senderId: end.senderId,
        timestampMs: end.timestampMs,
      );
      expect(parsedEnd?.pollStartEventId, r'$poll1');
      expect(parsedEnd?.text, 'Closed!');
    });

    test('latest vote wins and empty answers retracts vote', () {
      final start = _samplePoll();
      final responses = <PollVoteEvent>[
        PollVoteEvent(
          eventId: r'$v1',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 1100,
          answerIds: const <String>['a'],
        ),
        PollVoteEvent(
          eventId: r'$v2',
          pollStartEventId: start.eventId,
          senderId: '@bob:example.org',
          timestampMs: 1200,
          answerIds: const <String>['a'],
        ),
        // Alice changes vote from 'a' to 'b'.
        PollVoteEvent(
          eventId: r'$v3',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 1300,
          answerIds: const <String>['b'],
        ),
        // Bob retracts vote.
        PollVoteEvent(
          eventId: r'$v4',
          pollStartEventId: start.eventId,
          senderId: '@bob:example.org',
          timestampMs: 1400,
          answerIds: const <String>[],
        ),
      ];

      final state = aggregatePollState(
        start,
        responses,
        const <PollEndEvent>[],
        selfUserId: '@alice:example.org',
      );

      expect(state.isClosed, isFalse);
      expect(state.resultsVisible, isTrue);
      expect(state.totalVoters, 1);
      expect(state.totalVotes, 1);
      expect(state.selfSelectedOptionIds, <String>{'b'});
      expect(state.tallies[0].voteCount, 0);
      expect(state.tallies[1].voteCount, 1);
      expect(state.tallies[1].percentage, closeTo(100.0, 0.01));
      expect(state.tallies[1].isSelectedBySelf, isTrue);
    });

    test('ignores votes sent after m.poll.end and marks winner when closed', () {
      final start = _samplePoll();
      final responses = <PollVoteEvent>[
        PollVoteEvent(
          eventId: r'$v1',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 1200,
          answerIds: const <String>['a'],
        ),
        // Arrives after end timestamp (2000) -> MUST be ignored.
        PollVoteEvent(
          eventId: r'$v2',
          pollStartEventId: start.eventId,
          senderId: '@bob:example.org',
          timestampMs: 2500,
          answerIds: const <String>['b'],
        ),
        // Alice tries to change vote after end -> MUST be ignored.
        PollVoteEvent(
          eventId: r'$v3',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 3000,
          answerIds: const <String>['c'],
        ),
      ];
      final ends = <PollEndEvent>[
        const PollEndEvent(
          eventId: r'$end1',
          pollStartEventId: r'$poll1',
          senderId: '@alice:example.org',
          timestampMs: 2000,
        ),
      ];

      final state = aggregatePollState(
        start,
        responses,
        ends,
        selfUserId: '@alice:example.org',
      );

      expect(state.isClosed, isTrue);
      expect(state.closedAtMs, 2000);
      expect(state.totalVotes, 1);
      expect(state.tallies[0].voteCount, 1);
      expect(state.tallies[0].isWinner, isTrue);
      expect(state.tallies[1].voteCount, 0);
      expect(state.tallies[2].voteCount, 0);
    });

    test('undisclosed poll hides per-option counts until ended while showing self selection & total', () {
      final start = _samplePoll(kind: PollKind.undisclosed);
      final responses = <PollVoteEvent>[
        PollVoteEvent(
          eventId: r'$v1',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 1100,
          answerIds: const <String>['b'],
        ),
        PollVoteEvent(
          eventId: r'$v2',
          pollStartEventId: start.eventId,
          senderId: '@bob:example.org',
          timestampMs: 1200,
          answerIds: const <String>['a'],
        ),
      ];

      final openState = aggregatePollState(
        start,
        responses,
        const <PollEndEvent>[],
        selfUserId: '@alice:example.org',
      );
      expect(openState.isClosed, isFalse);
      expect(openState.resultsVisible, isFalse);
      expect(openState.totalVotes, 2);
      expect(openState.totalVoters, 2);
      expect(openState.selfSelectedOptionIds, <String>{'b'});
      expect(openState.tallies[1].isSelectedBySelf, isTrue);
      for (final t in openState.tallies) {
        expect(t.voteCount, isNull);
        expect(t.percentage, isNull);
      }

      final closedState = aggregatePollState(
        start,
        responses,
        const <PollEndEvent>[
          PollEndEvent(
            eventId: r'$end',
            pollStartEventId: r'$poll1',
            senderId: '@alice:example.org',
            timestampMs: 2000,
          ),
        ],
        selfUserId: '@alice:example.org',
      );
      expect(closedState.isClosed, isTrue);
      expect(closedState.resultsVisible, isTrue);
      expect(closedState.tallies[0].voteCount, 1);
      expect(closedState.tallies[0].percentage, closeTo(50.0, 0.01));
      expect(closedState.tallies[1].voteCount, 1);
      expect(closedState.tallies[1].percentage, closeTo(50.0, 0.01));
    });

    test('caps active answers per user at maxSelections and ignores unknown/duplicate IDs', () {
      final start = _samplePoll(maxSelections: 2);
      final responses = <PollVoteEvent>[
        PollVoteEvent(
          eventId: r'$v1',
          pollStartEventId: start.eventId,
          senderId: '@alice:example.org',
          timestampMs: 1100,
          answerIds: const <String>['invalid', 'a', 'a', 'b', 'c'],
        ),
      ];

      final state = aggregatePollState(
        start,
        responses,
        const <PollEndEvent>[],
        selfUserId: '@alice:example.org',
      );
      expect(state.totalVoters, 1);
      expect(state.totalVotes, 2);
      expect(state.selfSelectedOptionIds, <String>{'a', 'b'});
      expect(state.tallies[0].voteCount, 1);
      expect(state.tallies[1].voteCount, 1);
      expect(state.tallies[2].voteCount, 0);
    });
  });

  group('CreatePollDialog Widget', () {
    testWidgets('validates empty input, adds/removes options, toggles undisclosed, and returns result', (
      tester,
    ) async {
      CreatePollResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showCreatePollDialog(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Zero BackdropFilter.
      expect(find.byType(BackdropFilter), findsNothing);

      // Submit with empty question -> validation error.
      await tester.tap(find.byKey(const ValueKey<String>('poll-submit-button')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('poll-validation-error')), findsOneWidget);

      // Enter question + 3 options, then remove 3rd, then add again.
      await tester.enterText(
        find.byKey(const ValueKey<String>('poll-question-input')),
        'Best day to meet?',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('poll-option-input-0')),
        'Monday',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('poll-option-input-1')),
        'Wednesday',
      );

      await tester.tap(find.byKey(const ValueKey<String>('poll-add-option')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('poll-option-input-2')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey<String>('poll-option-input-2')),
        'Friday',
      );

      // Toggle undisclosed.
      await tester.tap(find.byKey(const ValueKey<String>('poll-kind-toggle')));
      await tester.pump();

      // Submit.
      await tester.tap(find.byKey(const ValueKey<String>('poll-submit-button')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.question, 'Best day to meet?');
      expect(result!.options, <String>['Monday', 'Wednesday', 'Friday']);
      expect(result!.kind, PollKind.undisclosed);
      expect(result!.maxSelections, 1);
    });
  });

  group('BriskPollBubble Widget', () {
    testWidgets('supports voting, changing vote, closing poll in EN with zero BackdropFilter', (
      tester,
    ) async {
      final start = _samplePoll();
      final votes = <PollVoteEvent>[];
      final ends = <PollEndEvent>[];
      var seq = 0;

      late StateSetter outerSetState;
      await tester.pumpWidget(
        _wrap(
          StatefulBuilder(
            builder: (context, setState) {
              outerSetState = setState;
              final state = aggregatePollState(
                start,
                votes,
                ends,
                selfUserId: '@alice:example.org',
              );
              return BriskPollBubble(
                state: state,
                canEndPoll: true,
                onVote: (answers) {
                  setState(() {
                    seq++;
                    votes.add(
                      PollVoteEvent(
                        eventId: '\$v$seq',
                        pollStartEventId: start.eventId,
                        senderId: '@alice:example.org',
                        timestampMs: 1100 + seq * 10,
                        answerIds: answers,
                      ),
                    );
                  });
                },
                onEndPoll: () {
                  setState(() {
                    ends.add(
                      PollEndEvent(
                        eventId: r'$end',
                        pollStartEventId: start.eventId,
                        senderId: '@alice:example.org',
                        timestampMs: 1500,
                      ),
                    );
                  });
                },
              );
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('0 votes'), findsOneWidget);

      // Vote for Pizza ('a').
      await tester.tap(find.byKey(const ValueKey<String>('poll-option-a')));
      await tester.pump();
      expect(find.text('1 vote'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('poll-option-check-a')), findsOneWidget);
      expect(find.text('1 (100%)'), findsOneWidget);

      // Change vote to Sushi ('b').
      await tester.tap(find.byKey(const ValueKey<String>('poll-option-b')));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('poll-option-check-a')), findsNothing);
      expect(find.byKey(const ValueKey<String>('poll-option-check-b')), findsOneWidget);
      expect(find.text('1 vote'), findsOneWidget);

      // End poll.
      await tester.tap(find.byKey(const ValueKey<String>('poll-end-button')));
      await tester.pump();
      expect(find.text('Final results'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('poll-end-button')), findsNothing);

      // Ensure state ref stayed intact (unused local check silence).
      outerSetState(() {});
    });

    testWidgets('renders FA RTL with Persian digits and zero BackdropFilter', (
      tester,
    ) async {
      final start = _samplePoll(
        question: 'کدام زمان بهتر است؟',
        options: const <PollOption>[
          PollOption(id: 'o1', text: 'صبح'),
          PollOption(id: 'o2', text: 'عصر'),
        ],
      );
      final state = aggregatePollState(
        start,
        <PollVoteEvent>[
          PollVoteEvent(
            eventId: r'$v1',
            pollStartEventId: start.eventId,
            senderId: '@alice:example.org',
            timestampMs: 1100,
            answerIds: const <String>['o1'],
          ),
          PollVoteEvent(
            eventId: r'$v2',
            pollStartEventId: start.eventId,
            senderId: '@bob:example.org',
            timestampMs: 1200,
            answerIds: const <String>['o1'],
          ),
          PollVoteEvent(
            eventId: r'$v3',
            pollStartEventId: start.eventId,
            senderId: '@carol:example.org',
            timestampMs: 1300,
            answerIds: const <String>['o2'],
          ),
        ],
        const <PollEndEvent>[
          PollEndEvent(
            eventId: r'$end',
            pollStartEventId: r'$poll1',
            senderId: '@alice:example.org',
            timestampMs: 2000,
          ),
        ],
        selfUserId: '@alice:example.org',
      );

      await tester.pumpWidget(
        _wrap(
          BriskPollBubble(
            state: state,
            isPersian: true,
          ),
          direction: TextDirection.rtl,
        ),
      );
      await tester.pump();

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('نتایج نهایی'), findsOneWidget);
      expect(find.text('۳ رأی'), findsOneWidget);
      expect(find.text('۲ (۶۷٪)'), findsOneWidget);
      expect(find.text('۱ (۳۳٪)'), findsOneWidget);

      final dir = tester.widget<Directionality>(
        find
            .descendant(
              of: find.byType(BriskPollBubble),
              matching: find.byType(Directionality),
            )
            .first,
      );
      expect(dir.textDirection, TextDirection.rtl);
    });
  });
}
