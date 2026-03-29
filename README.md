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
uvicorn app.main:app --reload --port 8000
```

API docs available at: `http://localhost:8000/docs`

### 3. Flutter App Setup

```bash
cd flutter_app
# Edit lib/core/constants/app_constants.dart
# Set supabaseUrl, supabaseAnonKey, apiBaseUrl

flutter pub get
flutter run
```

---

## Key Endpoints (FastAPI)

| Method | Path | Description |
|--------|------|-------------|
| POST | `/api/v1/documents/upload` | Upload document |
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

---

*Built with Flutter + Supabase + FastAPI*
