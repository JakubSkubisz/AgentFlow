FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
RUN useradd --create-home agentflow
WORKDIR /srv
COPY pyproject.toml ./
RUN pip install --no-cache-dir "fastapi>=0.110" "uvicorn>=0.29" "sqlalchemy>=2.0" "httpx>=0.27"
COPY app ./app
USER agentflow
ENV AGENTFLOW_DATABASE_URL=sqlite:////srv/data/agentflow.db AGENTFLOW_DATA_DIR=/srv/data
VOLUME ["/srv/data"]
EXPOSE 8000
CMD ["uvicorn", "app.main:create_app", "--factory", "--host", "0.0.0.0", "--port", "8000"]
