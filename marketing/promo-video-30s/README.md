# ExamSaver: 30-second promo video

A 30-second vertical ad (9:16) that ends on the Google Play badge. Every frame comes from one HTML page, driven by a single paused GSAP timeline. The app screens are built as real DOM at phone size (393×852), based on the Flutter code and the screenshots from 2026-09-26. The soundtrack and sound effects are synthesised in code; nothing is sampled or licensed.

## Files

| File | What it is |
|---|---|
| `examsaver-promo.mp4` | **Main deliverable.** Music + sound effects |
| `examsaver-promo-effects-only.mp4` | Sound effects only, for platforms where you add your own or trending audio |
| `examsaver-promo-silent.mp4` | No audio track |
| `thumbnail.png` / `thumbnail.jpg` | 1080×1920 cover frame at 12.9 s ("It writes the questions.") |
| `contact-sheet.png` | 22 frames pulled from the **encoded** MP4 |
| `audio/mix.wav` | Mastered soundtrack, 48 kHz / 24-bit |
| `audio/effects-only.wav` | Mastered effects-only track |
| `audio/stem-music.wav`, `audio/stem-sfx.wav` | Stems before the limiter, 32-bit float (can exceed 0 dBFS; they're never clipped) |
| `audio/audio-report.txt` | Loudness, true peak, and effect-vs-music balance at every sound event |
| `source/` | Editable source: the page, render/audio/verify scripts, fonts, and licences |

**Video specs.** 1080×1920, 60 fps, exactly 1,800 frames and 30.000 s. H.264 High@4.2, CRF 16, yuv420p, BT.709 primaries/transfer/matrix, TV range, `+faststart`.

**Audio specs.** AAC-LC 256 kb/s, 48 kHz stereo. Measured after AAC encoding and decoding:

| Version | Integrated loudness | True peak |
|---|---|---|
| Mix | −14.1 LUFS | −1.46 dBTP |
| Effects only | −14.5 LUFS | −1.71 dBTP |

## Scenes

Music runs at 120 BPM, so one bar is 2 s. Every scene cut lands on a bar line.

| # | Time | Background | On screen | Copy |
|---|---|---|---|---|
| 1 | 0.0–4.0 | Ink | Kinetic type; a pile of slides flies up | "Sunday · 11:48 PM" / "Exam in **3 days.**" / "**200** slides unread." / "Try **this.**" |
| 2 | 4.0–10.0 | Light (app background) | Phone rises on the music drop. **Add New Material**: tap **Browse Files**, `Cerebrovascular Diseases.pptx` drops in, then "AI is reading your notes…" goes Uploading → Extracting text → Ready | "Drop in **any lecture.**" and chips: PDF · Slides · Audio · YouTube · Handwritten notes |
| 3 | 10.0–16.0 | Indigo | Whip transition. "Generating questions…" with the app's real stage lines, then a hard cut to **Question 3/10**. Tap B; it turns correct. The explanation and the verbatim quote appear, then the camera pushes in on the quote | "It writes the **questions.**" then "And shows you **the line** in your notes." |
| 4 | 16.0–20.0 | Ink | Zoom-through cut. Flashcard flips to ANSWER; tap **GOOD · 3 days**; "3 days later"; the reminder notification drops in | "It knows when you're about to **forget.**" (the word fades, then returns when the reminder lands) |
| 5 | 20.0–24.0 | Mint | Phone flip-turn. Friends leaderboard: XP counts 940 → 1,065, "You" climbs from #3 to #1, confetti | "Then it turns into a **competition.**" |
| 6 | 24.0–26.0 | Indigo | Three phones: quiz · home · flashcard | "Turn any document into **smart study tools.**" |
| 7 | 26.0–30.0 | Indigo | Impact and logo; the search field types "ExamSaver"; Google Play badge | "What will it make from **your notes?**" · "**Free** to start" |

## Preview and edit

You need Node 18+, Google Chrome at the default macOS path, and Python 3 with `numpy scipy soundfile pyloudnorm`.

```bash
cd source
npm ci
npm run preview          # prints a URL; open …/index.html?preview for play/scrub controls
```

Add `&t=12.9` to the URL to jump to a time. Leave out `?preview` to see exactly what the renderer sees.

- **Copy.** Headlines are plain HTML under `<!-- Headlines -->` in `src/index.html`. Each `.mask > .ln` is one line, and `hl-mint` marks the accent colour. The in-phone content (question, options, flashcard, leaderboard people, notification) lives in the JS constants `MCQ`, `FC`, `PEOPLE` and the `scr*()` builders. The end-card text is under `<!-- End card -->`.
- **Timing.** Everything happens in `build()`, with times in seconds. Keep scene cuts on 2-second boundaries (4, 10, 16, 20, 24, 26) so they stay on the music's bar lines.
  - Sound effects follow automatically: every `ev(t, 'type')` call is exported and the soundtrack places its effect at that exact time.
  - The music's arrangement is hard-coded in `audio.py` (the `BARS` list and the `section()` calls). If you move a scene boundary, move the matching section there too.
- **Phone frame.** The default is a generic phone with a punch-hole camera, because the only call to action is Google Play. Run `DEVICE=iphone ./build.sh` for a Dynamic-Island style frame. No Apple logo is drawn in either.

## Re-render

```bash
cd source && ./build.sh          # ~5 min on 16 cores: video → events → audio → mux → verify
```

**How the render works.** `render.mjs` splits the 1,800 frames across 8 Node worker processes. Each worker drives its own Chrome through the same steps for every frame:

1. Seek the timeline to `frame / 60`.
2. Drop all compositor layers (`__freshen`), so layers whose transforms changed on earlier frames don't keep a stale, blurrier raster scale.
3. Wait for two `requestAnimationFrame`s.
4. Capture a PNG at 2× device scale and pipe it into ffmpeg.

ffmpeg lanczos-downscales each frame to 1080×1920 and encodes a segment. The segments are then joined with `-c copy`.

**Determinism check.** `npm run determinism` renders each of 10 test frames three ways: a direct seek, a play-through from 0, and a backward seek. Nine of the ten are pixel-identical. The tenth (3.717 s, mid-wipe) differs by at most 3/255 on 27 pixels, from glyph-cache rounding on scaled text.

**Verification** (`verify.py`):
- The contact sheet is pulled from the encoded file.
- Brand colours decoded from the MP4 match Chrome's render within 1.1/255: `#2D3186` primary, `#1FD6B0` icon mint, `#F0F4F8` app background, white.

## Where each on-screen claim comes from

| On screen | Source |
|---|---|
| Logo, colours | `assets/app-icon.svg`, `assets/lockup-dark.svg`; `flutter_app/lib/core/theme/app_colors.dart`; marketing tokens in `marketing/examsaver-september-story.html` |
| Fonts | Inter / Inter Display (the app's typeface, `flutter_app/assets/fonts`); Bricolage Grotesque (the lockup and landing-page display face) |
| "Turn any document into smart study tools." | Title of the live site, www.examsaverapp.com (checked 2026-09-26) |
| Upload formats, "Add New Material" copy | `features/materials/screens/add_material_screen.dart`; your screenshot |
| "AI is reading your notes…", Uploading file… / Extracting text… | `_AiProcessingCard` in `add_material_screen.dart`; `material_upload_provider.dart` |
| "Generating questions…" and stage lines | `features/practice/widgets/session_scaffolds.dart` |
| Quiz layout, "Next Question →" | `features/practice/screens/mcq_session_screen.dart` |
| "Shows you the line in your notes" | Material-based MCQs must include `reference`, a "Short verbatim quote (1–2 sentences) from the text" (`backend/app/services/ai_generator/generator.py`). The app shows it in the quote box. |
| Flashcard, AGAIN / HARD / GOOD / EASY with < 1 min / 1 day / 3 days / 7+ days | `features/practice/screens/flashcard_session_screen.dart` |
| "12 cards due today / Open Neurology and clear your queue in about 4 min." | Template in `core/services/notification_copy.dart` |
| Home copy ("…cards away from another daily win.", "One clear next step", stats) | `features/home/providers/home_provider.dart`, `features/home/screens/home_screen.dart` |
| Social tabs, stats card, leaderboard | Your Social screenshot. All people are fictional (hero "Amara"; the handles are invented) |
| "Free to start" | The free plan in `backend/app/services/plan_enforcement.py`: 3 uploads/month, 15 MCQs and 10 flashcards per document |
| Google Play badge | Official badge art from `assets/playstore.png`, unaltered. Package `com.examsaverapp.app` (`flutter_app/android/app/build.gradle.kts`) |

**Deliberately left off:**
- "Join thousands of students…" (no user count to check it against).
- Per-file upload limits (your two Add Material screenshots show 5 MB and 100 MB for the same account).
- Clerk-a-patient (your Practice screenshot shows a 401 error on it).
- Prices, and any App Store badge.

## Licences

- **Fonts:**
  - Inter and Bricolage Grotesque: SIL Open Font License (licence files in `source/src/fonts/`).
  - Material Icons: Apache 2.0.
- **GSAP:** Standard "no charge" licence.
- **Google Play badge:** use it under Google's badge guidelines (unaltered, with clear space).
- **Music and sound effects:** original; generated by `audio.py`.
