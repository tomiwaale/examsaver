import 'package:flutter_test/flutter_test.dart';

import 'package:examsaver/features/campaign/models/campaign_status.dart';
import 'package:examsaver/features/campaign/widgets/campaign_prompt.dart';

/// The weekly draw stopped being a permanent card on Home and became a sheet
/// that interrupts only when the user's standing actually changes.
///
/// The value of that is almost entirely in what it declines to show, which is
/// invisible by definition — you cannot spot a sheet that did not open by
/// using the app. So the rule is pinned here instead.
void main() {
  CampaignStatus status({
    bool active = true,
    CampaignBlock? blocked,
    int? week,
  }) =>
      CampaignStatus(
        active: active,
        weekNumber: week,
        blockedReason: blocked,
        eligible: blocked == null,
      );

  group('it interrupts when the standing changes', () {
    test('the first time we ever see a user', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(blocked: CampaignBlock.streak),
          lastSeen: null,
        ),
        isTrue,
        reason: 'a user who has never been told has to be told once',
      );
    });

    test('when they become eligible', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(),
          lastSeen: 'streak',
        ),
        isTrue,
      );
    });

    test('when they lose eligibility', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(blocked: CampaignBlock.streak),
          lastSeen: 'eligible',
        ),
        isTrue,
      );
    });

    test('when they win and enter cooldown', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(blocked: CampaignBlock.cooldown),
          lastSeen: 'eligible',
        ),
        isTrue,
      );
    });
  });

  group('it stays quiet otherwise', () {
    test('when nothing has moved', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(blocked: CampaignBlock.streak),
          lastSeen: 'streak',
        ),
        isFalse,
      );
    });

    test('for a new week at the same standing', () {
      // The regression this guards: putting the week number in the signature
      // quietly turns "on change" back into "every week", which is the noise
      // the card was removed for.
      final seen = CampaignPromptSeen.signature(status(week: 1));
      expect(
        CampaignPromptSeen.shouldPrompt(status: status(week: 2), lastSeen: seen),
        isFalse,
        reason: 'a new week is not news; a change in standing is',
      );
    });

    test('outside a running campaign', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(active: false),
          lastSeen: null,
        ),
        isFalse,
        reason: 'nothing to say once the campaign ends on 29 Nov',
      );
    });

    test('for a banned account, ever', () {
      expect(
        CampaignPromptSeen.shouldPrompt(
          status: status(blocked: CampaignBlock.banned),
          lastSeen: null,
        ),
        isFalse,
        reason: 'they cannot act on it; Profile still explains if they look',
      );
    });
  });

  test('the signature ignores everything except standing', () {
    expect(
      CampaignPromptSeen.signature(status(week: 1)),
      CampaignPromptSeen.signature(status(week: 9)),
    );
    expect(
      CampaignPromptSeen.signature(status()),
      isNot(CampaignPromptSeen.signature(status(blocked: CampaignBlock.plan))),
    );
  });
}
