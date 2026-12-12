FROM python:3.12-slim

WORKDIR /app
RUN pip install --no-cache-dir prometheus_client==0.21.1
COPY exporter.py /app/exporter.py

EXPOSE 9177
USER 65534:65534
CMD ["python", "-u", "/app/exporter.py"]
