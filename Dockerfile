# Backend Order Processing Service
FROM python:3.12-slim AS builder

# Copy application files and install dependencies
WORKDIR /app
COPY src/backend/requirements.txt ./.

RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    build-essential \
    libpq-dev \
    curl \
    && python -m venv /opt/venv \
    && /opt/venv/bin/python -m pip install -r requirements.txt

FROM python:3.12-slim AS runtime

# Environment configuration
ENV ENVIRONMENT="production"
ENV PATH="/opt/venv/bin:${PATH}"

WORKDIR /app
COPY --from=builder /opt/venv /opt/venv
COPY src/backend/ /app/

RUN groupadd --gid 10001 appuser \
    && useradd --uid 10001 --gid appuser --no-create-home appuser

RUN apt-get update \
    && apt-get install -y --no-install-recommends --only-upgrade libzstd1 \
    && rm -rf /var/lib/apt/lists/*

USER appuser

EXPOSE 8080

ENTRYPOINT ["python", "-m", "uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]