FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8080 \
    ADK_ALLOWED_ORIGINS=https://ashwani-ai.duckdns.org

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir --disable-pip-version-check --only-binary=:all: -r requirements.txt \
    && groupadd --gid 10001 app \
    && useradd --uid 10001 --gid app --create-home --shell /usr/sbin/nologin app

COPY --chown=10001:10001 chat_agent/ ./chat_agent/

USER 10001:10001
EXPOSE 8080
CMD ["sh", "-c", "exec adk web --host 0.0.0.0 --port ${PORT:-8080} --allow_origins \"${ADK_ALLOWED_ORIGINS:-https://ashwani-ai.duckdns.org}\""]
