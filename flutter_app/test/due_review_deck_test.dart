import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/features/practice/providers/study_set_provider.dart';

Map<String, dynamic> review(
  String setId,
  String cardId, {
  double ease = 2.5,
  int interval = 0,
  int reps = 0,
}) =>
    {
      'study_set_id': setId,
      'card_id': cardId,
      'card_index': 0,
      'ease_factor': ease,
      'interval_days': interval,
      'repetitions': reps,
      'next_review_at': '2020-01-01T00:00:00Z',
    };

Map<String, dynamic> set(String id, List<Map<String, dynamic>> items) =>
    {'id': id, 'items': items};

Map<String, dynamic> card(String? id, String front, String back) => {
      if (id != null) 'id': id,
      'front': front,
      'back': back,
    };

void main() {
  test('pulls cards from several sets into one deck', () {
    final deck = buildDueDeck(
      reviews: [review('s1', 'c1'), review('s2', 'c2')],
      sets: [
        set('s1', [card('c1', 'Krebs?', 'Citric acid cycle')]),
        set('s2', [card('c2', 'ICP?', 'Intracranial pressure')]),
      ],
    );

    expect(deck, hasLength(2));
    // Each card keeps its OWN set id — that is what lets a mixed deck save
    // reviews back to the right place.
    expect(deck.map((c) => c.studySetId), containsAll(['s1', 's2']));
  });

  test('drops a review whose card no longer exists in the set', () {
    // The stranded case: the deck was regenerated, so 'old-card' is gone but
    // its past-due review row survives.
    final deck = buildDueDeck(
      reviews: [review('s1', 'old-card'), review('s1', 'c1')],
      sets: [
        set('s1', [card('c1', 'Q', 'A')]),
      ],
    );

    expect(deck, hasLength(1));
    expect(deck.single.cardId, 'c1');
  });

  test('drops a review whose set is absent', () {
    // Archived, deleted, or not a flashcard set — it never comes back from the
    // query, so its reviews must not survive either.
    final deck = buildDueDeck(
      reviews: [review('gone', 'c1')],
      sets: [
        set('s1', [card('c1', 'Q', 'A')]),
      ],
    );

    expect(deck, isEmpty);
  });

  test('falls back to setId:index for items with no id of their own', () {
    final deck = buildDueDeck(
      reviews: [review('s1', 's1:1')],
      sets: [
        set('s1', [card(null, 'first', 'a'), card(null, 'second', 'b')]),
      ],
    );

    expect(deck.single.front, 'second');
    expect(deck.single.cardIndex, 1);
  });

  test('reads the position from the set, not the stale card_index', () {
    // card_index on the review says 0; the card actually sits at 1 now.
    final deck = buildDueDeck(
      reviews: [review('s1', 'c2')],
      sets: [
        set('s1', [card('c1', 'first', 'a'), card('c2', 'second', 'b')]),
      ],
    );

    expect(deck.single.cardIndex, 1);
    expect(deck.single.front, 'second');
  });

  test('carries SM-2 state through', () {
    final deck = buildDueDeck(
      reviews: [review('s1', 'c1', ease: 1.8, interval: 6, reps: 3)],
      sets: [
        set('s1', [card('c1', 'Q', 'A')]),
      ],
    );

    expect(deck.single.easeFactor, 1.8);
    expect(deck.single.intervalDays, 6);
    expect(deck.single.repetitions, 3);
  });

  test('skips malformed items rather than throwing', () {
    final deck = buildDueDeck(
      reviews: [review('s1', 'c1'), review('s1', 'c2')],
      sets: [
        set('s1', [
          {'id': 'c1', 'front': 'Q'}, // no back
          card('c2', 'Q2', 'A2'),
        ]),
      ],
    );

    expect(deck.single.cardId, 'c2');
  });
}
