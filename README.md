# Quizify 🚀

> Transform your documents into smart study tools — MCQs, flashcards, fill-in-the-blank, summaries, and AI-powered chat.

---

## Project Structure

```
quizify/
├── flutter_app/          # Flutter mobile app (iOS & Android)
├── backend/              # Python FastAPI backend
└── supabase/             # Database schema & migrations
```

---

## Tech Stack

| Layer | Technology |
|-------|-----------|
| Mobile | Flutter + Dart |
| State Management | Riverpod |
| Navigation | GoRouter |
| Backend | Python FastAPI |
| Database | Supabase (PostgreSQL) |
| Auth | Supabase Auth |
| Storage | Supabase Storage |
| Vectors / RAG | pgvector + OpenAI Embeddings |
| AI Generation | GPT-4o via OpenAI API |
| Spaced Repetition | SM-2 Algorithm |

---

## Features

- **Document Upload** — PDF, images (OCR), plain text, voice notes
- **AI Generation** — MCQs, flashcards, fill-in-the-blank, summaries
- **Spaced Repetition** — SM-2 algorithm for flashcard scheduling
- **Chat with Document** — RAG-powered Q&A grounded in your notes
- **Social** — Follow friends, shared streaks, leaderboard

---

## Getting Started

### 1. Supabase Setup

1. Create a project at [supabase.com](https://supabase.com)
2. Run the migration:
   ```
   supabase/migrations/001_initial_schema.sql
   ```
3. Create storage buckets: `documents`, `avatars`

### 2. Backend Setup

```bash
cd backend
cp .env.example .env
# Fill in SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, OPENAI_API_KEY

pip install -r requirements.txt
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

API docs available at: `http://localhost:8000/docs`

For scanned PDFs and image uploads, the backend now prefers `docTR` OCR by default
and falls back to PaddleOCR/Tesseract if `docTR` is unavailable at runtime.

### 3. Flutter App Setup

```bash
cd flutter_app
flutter pub get
flutter run
```

Backend URL behavior:

- Debug and release builds default to the live Railway backend: `https://giving-courtesy-production.up.railway.app`
- Override anytime with `--dart-define=API_BASE_URL=...`

Examples:

```bash
# Android emulator or physical device -> local backend on your laptop IP
flutter run --dart-define=API_BASE_URL=http://192.168.1.100:8000

# Use live Railway backend explicitly
flutter run --dart-define=API_BASE_URL=https://giving-courtesy-production.up.railway.app

# Default behavior now also uses live Railway
flutter run

# Release build using live backend
flutter build apk
```

### 4. Netlify Deployment

This repo includes a root-level [`netlify.toml`](/Users/apple/Desktop/quizify/netlify.toml:1) configured for the Flutter web app.

- Base directory: `flutter_app`
- Build command: `bash ../scripts/netlify-build.sh`
- Publish directory: `build/web`

The Netlify config also includes an SPA rewrite so Flutter routes like `/profile`
or `/materials/123` resolve to `index.html` instead of returning a 404.

If you want to deploy manually instead of connecting the repo, build locally and
upload the contents of `flutter_app/build/web`.

---

## Key Endpoints (FastAPI)

| Method | Path | Description |
|--------|------|-------------|
| POST | `/api/v1/documents/upload` | Upload document |
| DELETE | `/api/v1/documents/{material_id}` | Delete document |
| POST | `/api/v1/generate/mcqs` | Generate MCQs |
| POST | `/api/v1/generate/flashcards` | Generate flashcards |
| POST | `/api/v1/generate/fill-blank` | Generate fill-in-the-blank |
| POST | `/api/v1/generate/summary` | Generate summary |
| POST | `/api/v1/chat/{material_id}` | Chat with document |

---

## Spaced Repetition

Quizify implements the **SM-2** algorithm (the same basis as Anki and Duolingo's model):

- **Again** → Card is re-queued immediately
- **Hard** → Next review in 1 day
- **Good** → Next review in 3–4 days
- **Easy** → Next review in 7+ days (with ease bonus)

The ease factor adjusts dynamically based on performance, ensuring harder cards appear more frequently.

---

## Environment Variables

See `backend/.env.example` for all required variables.

The Flutter app configuration lives in:
`flutter_app/lib/core/constants/app_constants.dart`

For the new Supabase Edge Functions, also set:

- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY`
- `FIREBASE_SERVICE_ACCOUNT_JSON` or the split vars:
- `FIREBASE_PROJECT_ID`
- `FIREBASE_CLIENT_EMAIL`
- `FIREBASE_PRIVATE_KEY`
- `REENGAGEMENT_CRON_SECRET` for the cron-triggered re-engagement function

Deploy:

```bash
supabase functions deploy send-reengagement-notifications --no-verify-jwt
supabase functions deploy admin-push-notification
# Default avatars at signup (migration 093 triggers it; needs no extra env)
supabase functions deploy generate-avatar
```

---

*Built with Flutter + Supabase + FastAPI*
