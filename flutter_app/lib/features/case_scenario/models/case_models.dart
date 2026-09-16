/// Models for clinical case scenarios.
///
/// Hand-written `fromJson`, no freezed and no codegen — neither is used
/// anywhere in `lib/` despite both sitting in dev_dependencies, and a feature
/// that needs a build step to compile is a feature nobody can hotfix.
///
/// Every field the backend deliberately withholds while a session is live is
/// absent here too: there is no coverage map, no score and no blueprint on
/// [CaseSession]. Those arrive with the report, and only then.
library;

/// A published case, as the library lists it.
///
/// Built from `clinical_case_cards`, which excludes the blueprint — that column
/// holds the diagnosis and the marking scheme.
class CaseSummary {
  final String id;
  final String slug;
  final String title;
  final String department;
  final String examTarget;
  final String difficulty;

  /// How many marks are on the table. The nearest thing to a difficulty signal
  /// a student can act on.
  final int rubricItems;

  const CaseSummary({
    required this.id,
    required this.slug,
    required this.title,
    required this.department,
    required this.examTarget,
    required this.difficulty,
    this.rubricItems = 0,
  });

  factory CaseSummary.fromJson(Map<String, dynamic> j) => CaseSummary(
        id: j['id'] as String,
        slug: j['slug'] as String? ?? '',
        title: j['title'] as String? ?? 'Untitled case',
        department: j['department'] as String? ?? 'medicine',
        examTarget: j['exam_target'] as String? ?? 'mbbs_finals',
        difficulty: j['difficulty'] as String? ?? 'standard',
        rubricItems: (j['rubric_items'] as num?)?.toInt() ?? 0,
      );

  String get departmentLabel =>
      department[0].toUpperCase() + department.substring(1);

  String get examLabel => switch (examTarget) {
        'wacs_primaries' => 'WACS primaries',
        'osce' => 'OSCE station',
        _ => 'MB;BS finals',
      };

  /// Rough, and honest about it. Roughly twenty seconds a mark tracks what a
  /// real long case takes without pretending to precision we do not have.
  int get estimatedMinutes => ((rubricItems * 20) / 60).round().clamp(10, 60);
}

/// One line of the transcript.
class CaseTurn {
  /// 'student' | 'patient' | 'examiner' | 'consultant' | 'system'
  final String role;
  final String phase;
  final String content;

  /// 'verbatim' | 'model' | 'template' | 'fallback'. Null for the student.
  ///
  /// Carried so the app can tell an authored line from a generated one without
  /// guessing — and so a support thread can answer "did a model write this?".
  final String? renderSource;

  final bool disputed;
  final int? id;

  const CaseTurn({
    required this.role,
    required this.phase,
    required this.content,
    this.renderSource,
    this.disputed = false,
    this.id,
  });

  factory CaseTurn.fromJson(Map<String, dynamic> j) => CaseTurn(
        role: j['role'] as String? ?? 'system',
        phase: j['phase'] as String? ?? '',
        content: j['content'] as String? ?? '',
        renderSource: j['render_source'] as String?,
        disputed: j['disputed'] as bool? ?? false,
        id: (j['id'] as num?)?.toInt(),
      );

  bool get isStudent => role == 'student';

  /// An examination finding or an investigation result, read off a chart rather
  /// than spoken by the patient. Rendered differently for that reason.
  bool get isFinding => role == 'examiner';
}

/// A rubric item the student was credited with, and the words that earned it.
///
/// The evidence is the point: a student who disagrees with a mark can see the
/// utterance behind it rather than being told to accept the score.
class CaseCredit {
  final String rubricId;
  final String label;
  final String phase;
  final String? evidence;
  final bool critical;

  const CaseCredit({
    required this.rubricId,
    required this.label,
    required this.phase,
    this.evidence,
    this.critical = false,
  });

  factory CaseCredit.fromJson(Map<String, dynamic> j) => CaseCredit(
        rubricId: j['rubric_id'] as String? ?? '',
        label: j['label'] as String? ?? '',
        phase: j['phase'] as String? ?? '',
        evidence: j['evidence'] as String?,
        critical: j['critical'] as bool? ?? false,
      );
}

/// One phase's share of the mark.
class PhaseScore {
  final String phase;
  final double percent;
  final List<String> missed;

  const PhaseScore(
      {required this.phase, required this.percent, this.missed = const []});

  factory PhaseScore.fromJson(String phase, Map<String, dynamic> j) =>
      PhaseScore(
        phase: phase,
        percent: (j['percent'] as num?)?.toDouble() ?? 0,
        missed: (j['missed'] as List?)?.cast<String>() ?? const [],
      );

  String get label => phase.replaceAll('_', ' ');
}

/// The live session. Deliberately carries no marks.
class CaseSession {
  final String sessionId;
  final String caseId;
  final String title;
  final String department;
  final String phase;
  final String status;
  final String opening;
  final List<CaseTurn> turns;
  final int turnCount;
  final bool resumed;

  /// Vocabulary the recogniser is primed with. Shown in the transcript's detail
  /// sheet so a student disputing a misheard question can see what we boosted.
  final List<String> asrKeyterms;

  const CaseSession({
    required this.sessionId,
    required this.caseId,
    required this.title,
    required this.department,
    required this.phase,
    required this.status,
    required this.opening,
    this.turns = const [],
    this.turnCount = 0,
    this.resumed = false,
    this.asrKeyterms = const [],
  });

  factory CaseSession.fromJson(Map<String, dynamic> j) => CaseSession(
        sessionId: j['session_id'] as String,
        caseId: j['case_id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        department: j['department'] as String? ?? '',
        phase: j['phase'] as String? ?? 'biodata',
        status: j['status'] as String? ?? 'active',
        opening: j['opening'] as String? ?? '',
        turns: ((j['turns'] as List?) ?? const [])
            .map((t) => CaseTurn.fromJson(t as Map<String, dynamic>))
            .toList(),
        turnCount: (j['turn_count'] as num?)?.toInt() ?? 0,
        resumed: j['resumed'] as bool? ?? false,
        asrKeyterms: (j['asr_keyterms'] as List?)?.cast<String>() ?? const [],
      );

  CaseSession copyWith({
    String? phase,
    String? status,
    List<CaseTurn>? turns,
    int? turnCount,
  }) =>
      CaseSession(
        sessionId: sessionId,
        caseId: caseId,
        title: title,
        department: department,
        phase: phase ?? this.phase,
        status: status ?? this.status,
        opening: opening,
        turns: turns ?? this.turns,
        turnCount: turnCount ?? this.turnCount,
        resumed: resumed,
        asrKeyterms: asrKeyterms,
      );

  /// The clerking phases, in the order the engine walks them. Drives the rail.
  static const phases = [
    'biodata',
    'presenting_complaint',
    'hpc',
    'systemic_review',
    'past_history',
    'drug_history',
    'family_history',
    'social_history',
    'summary',
    'examination',
    'differential',
    'investigations',
    'management',
    'presentation',
    'viva',
    'report',
  ];

  int get phaseIndex => phases.indexOf(phase).clamp(0, phases.length - 1);

  String get phaseLabel => switch (phase) {
        'hpc' => 'History of complaint',
        'presenting_complaint' => 'Presenting complaint',
        'systemic_review' => 'Systemic review',
        'past_history' => 'Past history',
        'drug_history' => 'Drug history',
        'family_history' => 'Family history',
        'social_history' => 'Social history',
        'biodata' => 'Bio-data',
        _ => phase[0].toUpperCase() + phase.substring(1),
      };
}

/// One exchange: what the patient said back, and what it earned.
class CaseTurnResult {
  final String reply;
  final String replySource;
  final String who;

  /// Rubric labels credited by this utterance. Shown live, which is the only
  /// way a student ever tells us the recogniser misheard them.
  final List<String> credited;
  final String phase;
  final bool advanced;

  const CaseTurnResult({
    required this.reply,
    required this.replySource,
    required this.who,
    required this.phase,
    this.credited = const [],
    this.advanced = false,
  });

  factory CaseTurnResult.fromJson(Map<String, dynamic> j) {
    final reply = (j['reply'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CaseTurnResult(
      reply: reply['text'] as String? ?? '',
      replySource: reply['source'] as String? ?? 'verbatim',
      who: reply['who'] as String? ?? 'patient',
      phase: j['phase'] as String? ?? '',
      credited: ((j['matched'] as List?) ?? const [])
          .map((m) => (m as Map)['rubric_id'] as String?)
          .whereType<String>()
          .toList(),
      advanced: j['advanced'] as bool? ?? false,
    );
  }
}

/// The consultant's turn in the viva.
class VivaTurn {
  final String consultant;
  final String? questionId;
  final int index;
  final int total;
  final String phase;
  final bool finished;

  const VivaTurn({
    required this.consultant,
    required this.phase,
    this.questionId,
    this.index = 0,
    this.total = 0,
    this.finished = false,
  });

  factory VivaTurn.fromJson(Map<String, dynamic> j) => VivaTurn(
        consultant: j['consultant'] as String? ?? '',
        questionId: j['question_id'] as String?,
        index: (j['question_index'] as num?)?.toInt() ?? 0,
        total: (j['question_total'] as num?)?.toInt() ?? 0,
        phase: j['phase'] as String? ?? 'viva',
        finished: j['finished'] as bool? ?? false,
      );
}

/// The debrief. Everything the session held back.
class CaseReport {
  final double percent;
  final String outcome;
  final double penalty;
  final List<String> criticalMisses;
  final Map<String, PhaseScore> phases;
  final List<CaseCredit> earned;
  final List<CaseCredit> missed;
  final String diagnosis;
  final List<String> teachingPoints;
  final List<CaseTurn> turns;

  const CaseReport({
    required this.percent,
    required this.outcome,
    this.penalty = 0,
    this.criticalMisses = const [],
    this.phases = const {},
    this.earned = const [],
    this.missed = const [],
    this.diagnosis = '',
    this.teachingPoints = const [],
    this.turns = const [],
  });

  factory CaseReport.fromJson(Map<String, dynamic> j) {
    final score = (j['score'] as Map?)?.cast<String, dynamic>() ?? const {};
    final debrief = (j['debrief'] as Map?)?.cast<String, dynamic>() ?? const {};
    final truth = (debrief['truth'] as Map?)?.cast<String, dynamic>() ?? const {};
    final perPhase =
        (score['per_phase'] as Map?)?.cast<String, dynamic>() ?? const {};

    return CaseReport(
      percent: (score['percent'] as num?)?.toDouble() ?? 0,
      outcome: score['outcome'] as String? ?? 'fail',
      penalty: (score['penalty_total'] as num?)?.toDouble() ?? 0,
      criticalMisses:
          (score['critical_misses'] as List?)?.cast<String>() ?? const [],
      phases: {
        for (final e in perPhase.entries)
          e.key: PhaseScore.fromJson(e.key, (e.value as Map).cast<String, dynamic>())
      },
      earned: ((j['evidence'] as List?) ?? const [])
          .map((e) => CaseCredit.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      missed: ((j['missed'] as List?) ?? const [])
          .map((e) => CaseCredit.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      diagnosis: truth['diagnosis'] as String? ?? '',
      teachingPoints:
          (truth['teaching_points'] as List?)?.cast<String>() ?? const [],
      turns: ((j['turns'] as List?) ?? const [])
          .map((t) => CaseTurn.fromJson((t as Map).cast<String, dynamic>()))
          .toList(),
    );
  }

  /// A critical miss caps the outcome without touching the number, so the
  /// verdict and the percentage can disagree. That is the design, not a bug.
  bool get cappedByCriticalMiss => criticalMisses.isNotEmpty;
}
