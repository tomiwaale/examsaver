import 'package:flutter_test/flutter_test.dart';
import 'package:examsaver/core/utils/explanation_text.dart';

/// The two failures here are taken verbatim from a real session: the screen
/// ticked one option while the explanation under it named another. Quizzes
/// generated before the generator learned to move letters with the options are
/// still in the database, so the client has to cope with them on the way in.
void main() {
  group('reconcileExplanation', () {
    test('realigns a claim that contradicts the ticked option', () {
      // Ticked: A ("Disorders based on intoxication effects").
      const stale = "The correct answer is D. The text lists PKU and maple "
          "syrup urine disease under the 'BASED ON INTOXICATION EFFECTS' "
          "classification. Options A, B, and C represent other distinct "
          "classification categories mentioned in the text.";

      expect(
        reconcileExplanation(stale, 0),
        "The correct answer is A. The text lists PKU and maple syrup urine "
        "disease under the 'BASED ON INTOXICATION EFFECTS' classification. "
        "Options D, B, and C represent other distinct classification "
        "categories mentioned in the text.",
      );
    });

    test('leaves the letters alone when the claim already agrees', () {
      const sound = 'The correct answer is C. Phenylketonuria results from '
          'phenylalanine hydroxylase deficiency.';
      expect(reconcileExplanation(sound, 2), sound);
    });

    test('names exactly the three wrong options after a repair', () {
      // Ticked: C. Claim says B, so B and C trade places.
      const stale = 'The correct answer is B. Options A, C and D are wrong.';
      expect(
        reconcileExplanation(stale, 2),
        'The correct answer is C. Options A, B and D are wrong.',
      );
    });

    test('handles "option X is correct" phrasing', () {
      expect(
        reconcileExplanation('Option B is correct because it is specific.', 3),
        'Option D is correct because it is specific.',
      );
    });

    test('rewrites the letters, not the word introducing them', () {
      // "Choice" and "Alternatives" open with a letter in the A-H range.
      expect(
        reconcileExplanation('The answer is B. Choice C and Alternatives A '
            'and D are distractors.', 2),
        'The answer is C. Choice B and Alternatives A and D are distractors.',
      );
    });

    test('leaves letters that are not option references alone', () {
      for (final text in const [
        'The answer is A protein produced in the liver.',
        'The correct answer is vitamin B12 deficiency.',
        'Blood group B individuals carry the B antigen.',
      ]) {
        expect(reconcileExplanation(text, 3), text, reason: text);
      }
    });

    test('passes through explanations that name no letter', () {
      const text = 'ATP synthase uses the proton gradient to phosphorylate ADP.';
      expect(reconcileExplanation(text, 1), text);
      expect(reconcileExplanation(null, 1), isNull);
      expect(reconcileExplanation('', 1), '');
    });

    test('leaves the text untouched when no answer is known yet', () {
      // Competitions withhold the key until the student answers; -1 stands in.
      const text = 'The correct answer is B. It is the only enzyme listed.';
      expect(reconcileExplanation(text, -1), text);
    });
  });
}
