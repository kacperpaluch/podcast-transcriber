# Podcast Transcriber

[![image](https://github.com/kacperpaluch/podcast-transcriber/actions/workflows/image.yml/badge.svg)](https://github.com/kacperpaluch/podcast-transcriber/actions/workflows/image.yml)

Lokalna transkrypcja podcastów dla n8n. Przyjmuje URL pliku audio, transkrybuje
go na CPU (Cohere Transcribe 2 przez [CrispASR](https://github.com/CrispStrobe/CrispASR))
i odsyła gotowy tekst na webhook.

Cała aplikacja to **jeden plik, jeden kontener, jeden proces** — kolejka, API
i model w środku. RSS, podsumowania i powiadomienia zostają po stronie n8n.

```
n8n → POST /api/transcribe → kolejka SQLite → CrispASR → webhook z transkryptem → n8n
```

## Wymagania

- Docker z Compose v2
- x86_64 lub ARM64, **4+ rdzenie**, ~2,5 GB wolnego RAM na czas transkrypcji (więcej przy bardzo długich nagraniach)
- ~1,5 GB miejsca na model (pobiera się sam przy pierwszym zadaniu)

## Uruchomienie

```bash
git clone git@github.com:kacperpaluch/podcast-transcriber.git
cd podcast-transcriber
WEBHOOK_URL=https://twoj-n8n/webhook/xxx docker compose up -d
```

UI (lista ostatnich zadań) na `http://<host>:8130`.

**UI i API nie mają autoryzacji**, a port jest wystawiony na wszystkich interfejsach hosta.
Trzymaj aplikację w zaufanej sieci (LAN, VPN), nie wystawiaj jej wprost do internetu.

Dane trzymane są w katalogu zamontowanym jako `/data` — baza `app.db`, gotowe
transkrypty jako pliki `.txt` w `transcripts/`, pobrane audio w `audio/`
(kasowane po transkrypcji) i cache modelu w `models/`.

## Konfiguracja

Wszystko przez zmienne środowiskowe w `compose.yaml`:

| Zmienna | Domyślnie | Opis |
|---|---|---|
| `WEBHOOK_URL` | — | Adres, na który leci gotowy transkrypt. Pusty = tylko zapis do bazy. |
| `CPU_THREADS` | `4` | Wątki CrispASR. Zwiększanie **nie przyspiesza** — patrz [BENCHMARKS.md](BENCHMARKS.md). |
| `MAX_ATTEMPTS` | `3` | Ochrona przed pętlą restartów: jeśli zadanie tyle razy **ubiło cały proces** (np. przez OOM), dostaje status `error` zamiast wracać do kolejki. Zwykły wyjątek w trakcie transkrypcji kończy zadanie błędem od razu. |
| `MAX_AUDIO_MB` | `1000` | Limit rozmiaru pobieranego pliku. Przekroczenie przerywa pobieranie. |
| `WEBHOOK_MAX_ATTEMPTS` | `10` | Ile razy próbować dostarczyć webhook, zanim aplikacja odpuści. |
| `DB_PATH`, `AUDIO_DIR`, `MODELS_DIR`, `TRANSCRIPTS_DIR` | `/data/...` | Ścieżki wewnątrz kontenera. |

## API

### `POST /api/transcribe`

Dodaje zadanie do kolejki. Zwraca `202` i `job_id`.

```json
{
  "audio_url": "https://example.com/odcinek.mp3",
  "language": "pl",
  "episode_title": "Tytuł odcinka",
  "feed_name": "Nazwa kanału",
  "rss_feed_title": "Tytuł kanału z RSS",
  "feed_url": "https://example.com/rss.xml",
  "guid": "unikalny-id",
  "published_at": "2026-09-01T10:00:00+00:00"
}
```

Wymagany jest tylko `audio_url`. `language` pominięty = automatyczne wykrycie.
`guid` musi być unikalny — powtórzony zwraca `409`, co daje deduplikację za darmo.
Wyjątek: zadanie ze statusem `error` zgłoszone ponownie wraca do kolejki.

### `GET /api/jobs/{job_id}`

Zwraca wiersz zadania: `status` (`queued`, `running`, `done`, `error`),
`duration_seconds`, `transcript`, `error`. `progress_seconds` zostaje w odpowiedzi,
ale zawsze ma `0`: CrispASR oddaje tekst dopiero na końcu.

### `GET /`

Podgląd: bieżąca transkrypcja z długością nagrania, kolejka i 50 ostatnich zakończonych
zadań. Odświeża się sama co 5 s.

### `GET /jobs/{job_id}`

Strona odcinka: status, błąd z podpowiedzią, jak ponowić, oraz transkrypt
z przyciskiem kopiowania.

### `POST /jobs/{job_id}/webhook`

Wysyła webhook od nowa (licznik prób od zera) dla gotowego zadania, którego
webhook nie doszedł. Na stronie odcinka to przycisk „Wyślij webhook ponownie”.

## Pliki z transkryptami

Każdy gotowy transkrypt trafia też do `/data/transcripts/<id> - <tytuł>.txt`.
Przy starcie aplikacja dopisuje pliki dla transkryptów, które są w bazie, a na
dysku ich brakuje — po aktualizacji pojawi się więc cała dotychczasowa historia.
Źródłem prawdy pozostaje baza: nieudany zapis pliku tylko loguje błąd.

## Webhook

Po zakończeniu transkrypcji aplikacja wysyła `POST` na `WEBHOOK_URL`:

```json
{
  "event": "transcription_completed",
  "feed_name": "...", "rss_feed_title": "...", "feed_url": "...",
  "episode_title": "...", "guid": "...", "audio_url": "...",
  "published_at": "...", "language": "pl", "duration_seconds": 3408,
  "transcript": "pełna treść..."
}
```

Nieudana wysyłka **nie blokuje kolejki** — kolejna próba jest zapisywana w bazie
i podejmowana przez wątek roboczy między transkrypcjami, przed następnym zadaniem. Odstępy
rosną: 5 s → 15 s → 30 s → 1 min → 2 min → 5 min → 15 min → 1 h, do
`WEBHOOK_MAX_ATTEMPTS` prób. Dzięki temu restart n8n trwający godzinę nie gubi
niczego.

Gdyby wszystkie próby zawiodły, transkrypt zostaje w bazie i w pliku `.txt`,
z opisem w polu `error`. Na stronie odcinka można wtedy wysłać webhook
jeszcze raz.

**Kształt tego payloadu to kontrakt z n8n.** Zmiana wymaga zmiany workflow;
`test_app.py` pilnuje, żeby nie stało się to przypadkiem.

## Jak to działa

Jeden wątek roboczy bierze najstarsze zadanie ze statusem `queued`, pobiera
audio, transkrybuje i wysyła webhook. Sekwencyjność nie jest ustawieniem, tylko
konsekwencją jednego wątku — dzięki temu zużycie RAM jest stałe niezależnie od
tego, ile odcinków czeka w kolejce.

Transkrypcję robi binarka CrispASR z modelem Cohere Transcribe 2 (GGUF Q5_K,
tryb `clean` bez powtórzeń mówcy), uruchamiana osobno dla każdego zadania.
Model nie siedzi w RAM między zadaniami: bezczynna aplikacja zajmuje ~100 MB,
w trakcie pracy ~2,2 GB. Plik modelu pobiera się sam do `models/` przy pierwszym
zadaniu. Język bierze się z pola `language` zadania, a bez niego model wykrywa
go sam (pole zostaje wtedy puste w odpowiedzi i webhooku).

Pobieranie ma 3 próby co 30 s przy błędach sieci i odpowiedziach 5xx. Błąd 4xx albo
za duży plik kończy zadanie od razu.

Pobrany plik jest kasowany zawsze — także gdy pobieranie zerwie się w połowie
albo transkrypcja rzuci wyjątkiem. Audio po ubitym procesie sprząta następny start.

Transkrypcja trwająca ponad 6 godzin jest przerywana i kończy się błędem, żeby
zawieszony CrispASR nie zablokował kolejki.

Po restarcie zadania ze statusem `running` wracają do kolejki. Licznik `attempts`
chroni przed pętlą: zadanie, które `MAX_ATTEMPTS` razy ubiło proces (np. przez
OOM), ląduje jako `error` zamiast restartować aplikację w nieskończoność.

## Wydajność

Na AMD Ryzen 5 7530U (6C/12T): **~4,7× realtime**, czyli godzinny odcinek
w ~13 minut, przy ~2,2 GB RAM. Poprzedni silnik (whisper `large-v3-turbo`)
robił ~2,5–2,7× i gorzej radził sobie z nazwami własnymi.

Komplet pomiarów (whisper, Parakeet TDT, Qwen3-ASR, Cohere Transcribe 2 przez
`transformers` i CrispASR) wraz z porównaniem jakości polskich transkrypcji jest
w [BENCHMARKS.md](BENCHMARKS.md).

## Rozwój

```bash
docker build -t podcast:dev .
docker run --rm -v "$PWD/test_app.py:/app/test_app.py:ro" podcast:dev python test_app.py
```

Obraz `ghcr.io/kacperpaluch/podcast-transcriber` (`linux/amd64` i `linux/arm64`, `latest` + tag z krótkim SHA do rollbacku)
buduje GitHub Actions po każdym pushu na `main`, gdy `test_app.py` przejdzie w obrazie (`.github/workflows/image.yml`).
