FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
RUN mkdir -p /state /downloads && chown 10001:10001 /state && chmod 700 /state
COPY server.py dashboard_keys.py fishing_report.py LICENSE ./
COPY web/ ./web/
USER 10001:10001
EXPOSE 8787
VOLUME ["/state"]
HEALTHCHECK --interval=30s --timeout=5s --start-period=8s --retries=3 \
    CMD ["python","-c","from urllib.request import urlopen; urlopen('http://127.0.0.1:8787/healthz', timeout=3).read()"]
ENTRYPOINT ["python","server.py","--bind","0.0.0.0","--port","8787","--state","/state","--downloads","/downloads"]
