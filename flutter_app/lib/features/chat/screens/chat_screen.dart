import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../billing/models/subscription_model.dart';
import '../../billing/providers/subscription_provider.dart';
import '../../billing/screens/paywall_screen.dart';
import '../../billing/utils/upgrade_guard.dart';
import '../../materials/providers/materials_provider.dart';

class _Message {
  final String text;
  final bool isUser;
  final bool isGreeting;
  _Message(this.text, this.isUser, {this.isGreeting = false});
}

const _kGreeting =
    "Hi! I've analysed your document. Ask me anything about it — concepts, summaries, definitions, you name it.";

class ChatScreen extends ConsumerStatefulWidget {
  final String materialId;
  const ChatScreen({super.key, required this.materialId});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _ctrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _loading = false;
  bool _limitReached = false;
  bool _loadingHistory = true;

  // Accumulates the assistant's answer as SSE chunks arrive. Null while no
  // delta has landed yet — the typing bubble shows instead of an empty one.
  String? _streamingText;

  // Baseline usage when this screen was opened; incremented locally on each send.
  late int _usedAtOpen;
  int _sentThisSession = 0;

  final List<_Message> _messages = [];

  @override
  void initState() {
    super.initState();
    _usedAtOpen = ref.read(subscriptionProvider).usage.chatMessagesUsed;
    _loadHistory();
  }

  // ── History ──────────────────────────────────────────────────────────────

  Future<void> _loadHistory() async {
    try {
      final session = Supabase.instance.client.auth.currentSession;
      final uri = Uri.parse(
          '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/chat/${widget.materialId}');

      final response = await http.get(
        uri,
        headers: {
          if (session != null) 'Authorization': 'Bearer ${session.accessToken}',
        },
      );

      if (!mounted) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rows = (data['messages'] as List<dynamic>?) ?? [];
        setState(() {
          if (rows.isEmpty) {
            _messages.add(_Message(_kGreeting, false, isGreeting: true));
          } else {
            _messages.addAll(rows.map((r) {
              final row = r as Map<String, dynamic>;
              return _Message(
                row['content'] as String? ?? '',
                row['role'] == 'user',
              );
            }));
          }
        });
      } else {
        setState(() => _messages.add(_Message(_kGreeting, false, isGreeting: true)));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _messages.add(_Message(_kGreeting, false, isGreeting: true)));
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
      _scrollToBottom();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  // ── Usage helpers ────────────────────────────────────────────────────────

  int get _totalUsed => _usedAtOpen + _sentThisSession;

  /// null = unlimited
  int? _remaining(PlanLimits limits) {
    final cap = limits.chatMessagesPerDay;
    if (cap == -1) return null;
    return (cap - _totalUsed).clamp(0, cap);
  }

  bool _isAtLimit(PlanLimits limits) {
    final r = _remaining(limits);
    return r != null && r <= 0;
  }

  // ── Send ─────────────────────────────────────────────────────────────────

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _loading) return;

    final limits = ref.read(planLimitsProvider);

    // Pre-check: don't send if already at limit
    if (_isAtLimit(limits)) {
      _showLimitPaywall(limits);
      return;
    }

    // Build history from the conversation so far (excluding the onboarding
    // greeting) before appending the new question that's about to be sent.
    final priorTurns = _messages.where((m) => !m.isGreeting).toList();
    final recentTurns = priorTurns.length > 20
        ? priorTurns.sublist(priorTurns.length - 20)
        : priorTurns;
    final history = recentTurns
        .map((m) => {'role': m.isUser ? 'user' : 'assistant', 'content': m.text})
        .toList();

    _ctrl.clear();
    setState(() {
      _messages.add(_Message(text, true));
      _loading = true;
      _streamingText = null;
    });
    _scrollToBottom();

    final client = http.Client();
    try {
      final session = Supabase.instance.client.auth.currentSession;
      final uri = Uri.parse(
          '${AppConstants.apiBaseUrl}${AppConstants.apiVersion}/chat/${widget.materialId}');

      final request = http.Request('POST', uri)
        ..headers['Content-Type'] = 'application/json'
        ..headers.addAll(
            session != null ? {'Authorization': 'Bearer ${session.accessToken}'} : {})
        ..body = jsonEncode({'question': text, 'history': history});

      final streamed = await client.send(request);

      if (!mounted) return;

      // Anything that isn't a 200 is a normal (non-streamed) JSON error body —
      // the backend only starts streaming once auth/ownership/quota all pass.
      if (streamed.statusCode == 402) {
        final body = await streamed.stream.bytesToString();
        setState(() => _loading = false);
        _handleUpgradeError(body, limits);
        return;
      }
      if (streamed.statusCode != 200) {
        await streamed.stream.bytesToString(); // drain so the connection closes cleanly
        setState(() {
          _messages.add(_Message(
              'Sorry, something went wrong (${streamed.statusCode}). Please try again.',
              false));
          _loading = false;
        });
        return;
      }

      final lines = streamed.stream.transform(utf8.decoder).transform(const LineSplitter());
      await for (final line in lines) {
        if (!mounted) return;
        if (!line.startsWith('data: ')) continue;
        final payload = line.substring('data: '.length);
        if (payload.isEmpty) continue;

        final event = jsonDecode(payload) as Map<String, dynamic>;

        if (event['delta'] != null) {
          setState(() => _streamingText = (_streamingText ?? '') + (event['delta'] as String));
          _scrollToBottom();
        } else if (event['error'] != null) {
          setState(() {
            _messages.add(_Message(event['error'] as String, false));
            _loading = false;
            _streamingText = null;
          });
        } else if (event['done'] == true) {
          setState(() {
            _messages.add(_Message(
                _streamingText ?? "Sorry, I couldn't generate a response.", false));
            _sentThisSession++;
            _loading = false;
            _streamingText = null;
          });

          final serverRemaining = event['remaining'] as int?;
          if (serverRemaining != null && serverRemaining <= 0) {
            setState(() => _limitReached = true);
          }
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add(_Message(
            'Could not reach the server. Make sure the backend is running.',
            false));
        _loading = false;
        _streamingText = null;
      });
    } finally {
      client.close();
    }

    _scrollToBottom();
  }

  void _handleUpgradeError(String body, PlanLimits limits) {
    try {
      final data = jsonDecode(body) as Map<String, dynamic>;
      final detail = data['detail'] as Map<String, dynamic>? ?? {};
      UpgradeGuard.handleBackendUpgradeError(
        context,
        ref,
        reason: detail['reason'] as String? ?? 'chat_limit',
        message:
            detail['message'] as String? ?? 'Upgrade to continue chatting.',
      ).then((_) {
        if (mounted) {
          // Refresh usage after paywall
          ref.read(subscriptionProvider.notifier).fetchStatus();
          setState(() {
            _usedAtOpen = ref.read(subscriptionProvider).usage.chatMessagesUsed;
            _sentThisSession = 0;
            _limitReached = false;
          });
        }
      });
    } catch (_) {
      _showLimitPaywall(limits);
    }
  }

  Future<void> _showLimitPaywall(PlanLimits limits) async {
    final plan = ref.read(planTierProvider);
    final reason = plan == PlanTier.standard
        ? UpgradeReason.chatLimit
        : UpgradeReason.chatLimit;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.92,
        maxChildSize: 0.97,
        minChildSize: 0.6,
        builder: (_, __) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: PaywallScreen(reason: reason),
        ),
      ),
    );

    if (!mounted) return;
    await ref.read(subscriptionProvider.notifier).fetchStatus();
    setState(() {
      _usedAtOpen = ref.read(subscriptionProvider).usage.chatMessagesUsed;
      _sentThisSession = 0;
      _limitReached = false;
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final materialAsync = ref.watch(materialDetailProvider(widget.materialId));
    final materialTitle = materialAsync.valueOrNull?.title ?? 'Document Chat';
    final limits = ref.watch(planLimitsProvider);
    final plan = ref.watch(planTierProvider);
    final remaining = _remaining(limits);
    final atLimit = _isAtLimit(limits) || _limitReached;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Chat with Document', style: AppTextStyles.labelLarge),
            Text(
              materialTitle,
              style: AppTextStyles.caption.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
        actions: [
          // Usage badge for non-premium users
          if (plan != PlanTier.premium && remaining != null) ...[
            _UsageBadge(remaining: remaining, cap: limits.chatMessagesPerDay),
            const SizedBox(width: 8),
          ] else ...[
            Container(
              margin: const EdgeInsets.only(right: 16),
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: AppColors.success,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          // Suggested questions
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _SuggestedChip(
                    label: 'Summarise key concepts',
                    onTap: () {
                      _ctrl.text =
                          'Summarise the key concepts in this document';
                      _send();
                    },
                  ),
                  const SizedBox(width: 8),
                  _SuggestedChip(
                    label: 'What are the main topics?',
                    onTap: () {
                      _ctrl.text = 'What are the main topics covered?';
                      _send();
                    },
                  ),
                  const SizedBox(width: 8),
                  _SuggestedChip(
                    label: 'Quiz me',
                    onTap: () {
                      _ctrl.text = 'Ask me a question to test my understanding';
                      _send();
                    },
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),

          // Messages
          Expanded(
            child: _loadingHistory
                ? const Center(
                    child: CircularProgressIndicator(
                      color: AppColors.primary,
                      strokeWidth: 2.5,
                    ),
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + (_loading ? 1 : 0),
                    itemBuilder: (ctx, i) {
                      if (i == _messages.length) {
                        // Typing bubble until the first chunk lands, then the
                        // answer grows in place as more chunks stream in.
                        return _streamingText == null
                            ? const _TypingBubble()
                            : _MessageBubble(message: _Message(_streamingText!, false));
                      }
                      return _MessageBubble(message: _messages[i]);
                    },
                  ),
          ),

          // Limit reached banner OR input bar
          if (atLimit)
            _LimitReachedBanner(
              plan: plan,
              cap: limits.chatMessagesPerDay,
              onUpgrade: () => _showLimitPaywall(limits),
            )
          else
            _InputBar(
              controller: _ctrl,
              loading: _loading,
              onSend: _send,
            ),
        ],
      ),
    );
  }
}

// ── Widgets ───────────────────────────────────────────────────────────────────

class _UsageBadge extends StatelessWidget {
  final int remaining;
  final int cap;

  const _UsageBadge({required this.remaining, required this.cap});

  @override
  Widget build(BuildContext context) {
    final isLow = remaining <= 1;
    final color = isLow ? AppColors.error : AppColors.textSecondary;
    return Container(
      margin: const EdgeInsets.only(right: 16),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$remaining/$cap prompts',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
          fontFamily: AppTextStyles.bodyFont,
        ),
      ),
    );
  }
}

class _LimitReachedBanner extends StatelessWidget {
  final PlanTier plan;
  final int cap;
  final VoidCallback onUpgrade;

  const _LimitReachedBanner({
    required this.plan,
    required this.cap,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    final nextPlan = plan == PlanTier.standard ? 'Premium' : 'Standard';
    final nextLimit = plan == PlanTier.standard ? 'unlimited' : '6';

    return Container(
      color: AppColors.surface,
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.lock_rounded,
                  color: AppColors.primary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "You've used all $cap prompts",
                    style: AppTextStyles.labelLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Upgrade to $nextPlan for $nextLimit prompts.',
                    style: AppTextStyles.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              onTap: onUpgrade,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  gradient: AppColors.primaryGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Upgrade',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    fontFamily: AppTextStyles.bodyFont,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  final TextEditingController controller;
  final bool loading;
  final VoidCallback onSend;

  const _InputBar({
    required this.controller,
    required this.loading,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      padding: EdgeInsets.fromLTRB(
          16, 12, 16, MediaQuery.of(context).viewInsets.bottom + 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              maxLines: null,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(
                hintText: 'Ask anything about this document…',
                filled: true,
                fillColor: AppColors.surfaceVariant,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: loading ? null : onSend,
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: loading ? AppColors.textMuted : AppColors.primary,
                shape: BoxShape.circle,
                boxShadow: loading
                    ? null
                    : [
                        BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.3),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
              ),
              child:
                  const Icon(Icons.send_rounded, color: Colors.white, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final _Message message;
  const _MessageBubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (!isUser) ...[
            Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
              ),
              child:
                  const Icon(Icons.bolt_rounded, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isUser ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(isUser ? 18 : 4),
                  bottomRight: Radius.circular(isUser ? 4 : 18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              // One SelectionArea per bubble: the body is built from many
              // separate Text widgets (paragraphs, headings, list items), and
              // without this each one would be its own selection island, so a
              // whole answer could never be copied in a single drag.
              child: SelectionArea(
                child: _FormattedMessageText(
                  text: message.text,
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: isUser ? Colors.white : AppColors.textPrimary,
                  ),
                  accentColor: isUser ? Colors.white : AppColors.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormattedMessageText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Color accentColor;

  const _FormattedMessageText({
    required this.text,
    required this.style,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final normalized = text.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      return Text('', style: style);
    }

    final widgets = <Widget>[];
    final lines = normalized.split('\n');
    final paragraphBuffer = <String>[];
    bool lastWasSpacer = false;

    void flushParagraph() {
      if (paragraphBuffer.isEmpty) return;
      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text.rich(
            TextSpan(
                children: _parseInlineMarkdown(paragraphBuffer.join('\n'))),
          ),
        ),
      );
      paragraphBuffer.clear();
      lastWasSpacer = false;
    }

    for (final rawLine in lines) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        flushParagraph();
        if (!lastWasSpacer && widgets.isNotEmpty) {
          widgets.add(const SizedBox(height: 10));
          lastWasSpacer = true;
        }
        continue;
      }

      final headingMatch = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(trimmed);
      if (headingMatch != null) {
        flushParagraph();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: Text(
              headingMatch.group(2)!,
              style: style.copyWith(
                fontSize: style.fontSize != null ? style.fontSize! + 1.5 : 15.5,
                fontWeight: FontWeight.w800,
                color: accentColor,
                height: 1.35,
              ),
            ),
          ),
        );
        lastWasSpacer = false;
        continue;
      }

      final numberedMatch = RegExp(r'^(\s*)(\d+)\.\s+(.*)$').firstMatch(line);
      if (numberedMatch != null) {
        flushParagraph();
        widgets.add(
          _buildListItem(
            marker: '${numberedMatch.group(2)}.',
            content: numberedMatch.group(3)!,
            indent: _indentFor(numberedMatch.group(1)!),
          ),
        );
        lastWasSpacer = false;
        continue;
      }

      final bulletMatch = RegExp(r'^(\s*)[-*]\s+(.*)$').firstMatch(line);
      if (bulletMatch != null) {
        flushParagraph();
        widgets.add(
          _buildListItem(
            marker: '•',
            content: bulletMatch.group(2)!,
            indent: _indentFor(bulletMatch.group(1)!),
          ),
        );
        lastWasSpacer = false;
        continue;
      }

      paragraphBuffer.add(trimmed);
    }

    flushParagraph();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  double _indentFor(String whitespace) {
    final spaces = whitespace.length;
    return (spaces / 2).floorToDouble() * 14;
  }

  Widget _buildListItem({
    required String marker,
    required String content,
    required double indent,
  }) {
    return Padding(
      padding: EdgeInsets.only(left: indent, top: 3, bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: marker == '•' ? 16 : 24,
            child: Text(
              marker,
              style: style.copyWith(
                fontWeight: FontWeight.w800,
                color: accentColor,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text.rich(
              TextSpan(children: _parseInlineMarkdown(content.trim())),
            ),
          ),
        ],
      ),
    );
  }

  List<InlineSpan> _parseInlineMarkdown(String input) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'(\*\*.+?\*\*|`.+?`)');
    var cursor = 0;

    for (final match in pattern.allMatches(input)) {
      if (match.start > cursor) {
        spans.add(TextSpan(
          text: input.substring(cursor, match.start),
          style: style,
        ));
      }

      final token = match.group(0)!;
      if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(TextSpan(
          text: token.substring(2, token.length - 2),
          style: style.copyWith(fontWeight: FontWeight.w800),
        ));
      } else if (token.startsWith('`') && token.endsWith('`')) {
        spans.add(TextSpan(
          text: token.substring(1, token.length - 1),
          style: style.copyWith(
            fontFamily: 'monospace',
            backgroundColor: accentColor.withValues(alpha: 0.10),
            fontWeight: FontWeight.w700,
          ),
        ));
      }

      cursor = match.end;
    }

    if (cursor < input.length) {
      spans.add(TextSpan(
        text: input.substring(cursor),
        style: style,
      ));
    }

    if (spans.isEmpty) {
      spans.add(TextSpan(text: input, style: style));
    }

    return spans;
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: const BoxDecoration(
              color: AppColors.primary, shape: BoxShape.circle),
          child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 18),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: List.generate(
              3,
              (i) => Container(
                margin: EdgeInsets.only(left: i > 0 ? 4 : 0),
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: AppColors.textMuted,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SuggestedChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SuggestedChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
        ),
        child: Text(
          label,
          style: AppTextStyles.labelMedium.copyWith(color: AppColors.primary),
        ),
      ),
    );
  }
}
