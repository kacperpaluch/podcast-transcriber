# Podcast Transcriber — zasady dla agentów

Jeden proces FastAPI w `app.py`: API, kolejka w SQLite i Cohere Transcribe 2 na CPU przez binarkę CrispASR. n8n wysyła URL audio, a aplikacja odsyła transkrypt webhookiem.

## Zasady

- Kształt payloadu webhooka (`payload_for`) to kontrakt z workflow n8n. Nie zmieniaj pól bez wyraźnej prośby. `test_app.py` pilnuje listy pól.
- Jeden wątek roboczy i transkrypcje po kolei to celowa decyzja: zużycie RAM nie zależy od długości kolejki. Nie dodawaj równoległości.
- Pobrany plik audio jest usuwany zawsze, także po błędzie. Zadania `running` po restarcie wracają do kolejki, a `MAX_ATTEMPTS` chroni przed pętlą po OOM. Zachowaj to przy zmianach w `worker()` i `process()`.
- Model i ustawienia wydajności są rozstrzygnięte w `BENCHMARKS.md` (Cohere Transcribe 2 GGUF Q5_K, tryb `clean`, 4 wątki). Nie zmieniaj ich bez nowego pomiaru. W tym samym pliku są opcje już odrzucone.
- Cały interfejs to HTML renderowany w `app.py`, po polsku, bez budowania i bez zależności frontendowych. Kierunek wyglądu: `PRODUCT.md`.
- Zależności Pythona i CrispASR instaluje `Dockerfile`, z przypiętymi wersjami i sumą SHA-256 binarki. Rewizja modelu jest przypięta w `MODEL_URL`.

## Weryfikacja

Testy uruchamiaj w obrazie, w tym samym środowisku co produkcja:

```bash
docker build -t podcast:dev .
docker run --rm -v "$PWD/test_app.py:/app/test_app.py:ro" podcast:dev python test_app.py
```
