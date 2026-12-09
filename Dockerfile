FROM python:3.11-slim

RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir \
    fastapi==0.115.6 uvicorn==0.34.0 httpx==0.28.1

# CrispASR: binarka CPU z bibliotekami; model GGUF pobiera aplikacja przy pierwszym zadaniu.
ARG TARGETARCH
ARG CRISPASR_VERSION=0.8.57
RUN set -e; case "$TARGETARCH" in \
      arm64) A=arm64;  SUM=d4fd9a8e3dc8e3e7901ae8c456fe04681b4c2185f70285692902b7e22c31cb22 ;; \
      *)     A=x86_64; SUM=fbe7f34ce647eb0c76e020bc2295c37d17ae8f166a3a9f009c16877aaec838d4 ;; \
    esac; \
    python -c "import sys, urllib.request; urllib.request.urlretrieve(sys.argv[1], '/tmp/c.tgz')" \
      "https://github.com/CrispStrobe/CrispASR/releases/download/v$CRISPASR_VERSION/crispasr-linux-$A.tar.gz"; \
    echo "$SUM  /tmp/c.tgz" | sha256sum -c -; \
    mkdir /opt/crispasr && tar -xzf /tmp/c.tgz -C /opt/crispasr --strip-components=1 && rm /tmp/c.tgz; \
    /opt/crispasr/crispasr --help > /dev/null

WORKDIR /app
COPY app.py .

ENV PYTHONUNBUFFERED=1
EXPOSE 8080
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8080"]
