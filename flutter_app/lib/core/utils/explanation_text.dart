/// Keeps an explanation's option letters in step with the options it is shown
/// beside.
///
/// Explanations routinely name the answer by letter — "The correct answer is
/// D.", "Options A, B and C are other categories" — and those letters describe
/// whatever order the options were in when the model wrote them. Options get
/// re-ordered after that (generation shuffles them so the answer isn't always
/// A, and the question bank re-shuffles on every draw), which strands the
/// letters: the screen ticks option A while the explanation underneath insists
/// the answer is D. The generator now moves the letters with the options, but
/// every quiz saved before that fix still carries stale ones, and a model
/// occasionally miscounts its own list — so this is the last line of defence,
/// applied as questions are parsed, whatever produced them.
///
/// The repair transposes the letter the explanation claims with the one that is
/// actually correct. That fixes the headline claim and keeps collective
/// statements about the wrong options ("options A, B and C are…") naming
/// exactly the other three. A claim about one *specific* distractor can still
/// point at the wrong option — the original ordering is gone, so nothing can
/// recover that — but the contradiction the student actually sees is gone.
library;

/// A single option letter, optionally in parentheses: `B`, `(B)`.
const String _letter = r'\(?[A-H]\)?';

/// What joins letters in a list: `A, B and C`, `A & B`, `A/B`.
const String _letterJoin =
    r'(?:\s*,\s*(?:and\s+|or\s+)?|\s+(?:and|or)\s+|\s*[&/]\s*)';

const String _letterList = '$_letter(?:$_letterJoin$_letter)*';

/// Letters in a phrase that is unmistakably referring to an option. A bare "B"
/// elsewhere in the text is far more likely to be vitamin B or a blood group,
/// so only these shapes are ever rewritten.
///
/// The lead phrase is captured apart from the letters so only the letters are
/// rewritten: "Choice C" and "Alternatives A and B" lead with a letter that is
/// itself in A–H, and substituting across the whole match mangles them.
final RegExp _letterRef = RegExp(
  // "option B", "options A, B and C", "the correct choice is D"
  r'(\b(?:[Oo]ptions?|[Cc]hoices?|[Aa]lternatives?)\s+(?:is\s+|are\s+)?)'
  '($_letterList)'
  r'(?![A-Za-z])'
  // "the answer is D." — trailing letter only, so "the answer is A protein"
  // (an ordinary sentence) is left alone.
  r'|(\b[Aa]nswers?\s+(?:is|are|was|were)\s*:?\s*)'
  '($_letterList)'
  r'(?=\s*(?:[.,;:!?)\]]|$))',
);

/// The letter an explanation claims is the right one, if it names one.
final RegExp _answerClaim = RegExp(
  r'\b[Aa]nswers?\s+(?:is|was)\s*:?\s*\(?([A-H])\)?(?=\s*(?:[.,;:!?)\]]|$))'
  r'|\b(?:[Oo]ption|[Cc]hoice)\s+\(?([A-H])\)?\s+(?:is|was)\s+'
  r'(?:the\s+)?(?:correct|right)\b',
);

/// Returns [explanation] with any stale option letters realigned to
/// [correctIndex]. Null, empty, or letter-free explanations come back untouched.
String? reconcileExplanation(String? explanation, int correctIndex) {
  if (explanation == null || explanation.isEmpty) return explanation;
  if (correctIndex < 0 || correctIndex > 7) return explanation;

  final match = _answerClaim.firstMatch(explanation);
  if (match == null) return explanation;

  final claimed = match.group(1) ?? match.group(2);
  final actual = String.fromCharCode(65 + correctIndex);
  if (claimed == null || claimed == actual) return explanation;

  final swap = {claimed: actual, actual: claimed};
  return explanation.replaceAllMapped(_letterRef, (ref) {
    final lead = ref[1] ?? ref[3]!;
    final letters = ref[2] ?? ref[4]!;
    return lead +
        letters.replaceAllMapped(
          RegExp(r'[A-H]'),
          (letter) => swap[letter[0]] ?? letter[0]!,
        );
  });
}
