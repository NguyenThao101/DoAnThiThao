# Backend Chatbot (OpenAI)

This backend exposes `GET /chatbot/search?q=...` on the same port as the API (default `3000`).

## Setup

1) Install dependencies in `backend/`.
2) Add an OpenAI key in `.env`.

Environment variables:
- `OPENAI_API_KEY` (required for LLM responses)
- `OPENAI_MODEL` (optional, default `gpt-4o-mini`)

## Quick Check (no API key needed)

This prints the prompt + fallback response using sample data:

```powershell
node chatbot_smoketest.js
```

## Run Server

```powershell
npm install
npm run start
```

## Test Endpoint

```powershell
Invoke-WebRequest "http://localhost:3000/chatbot/search?q=quán phở ngon ở Hà Nội" | Select-Object -ExpandProperty Content
```

