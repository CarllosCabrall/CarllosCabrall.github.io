# MotorVigia — Python 3 stdlib, sem dependências externas para instalar.
FROM python:3.12-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    MOTORVIGIA_HOST=0.0.0.0 \
    MOTORVIGIA_PORTA=8080 \
    MOTORVIGIA_DB=/app/dados/motorvigia.db

WORKDIR /app
COPY app ./app

RUN useradd --create-home --uid 10001 motorvigia \
    && mkdir -p /app/dados \
    && chown -R motorvigia:motorvigia /app
USER motorvigia

EXPOSE 8080
VOLUME ["/app/dados"]

HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
    CMD python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/api/saude', timeout=2)"

CMD ["python3", "-m", "app", "servir"]
