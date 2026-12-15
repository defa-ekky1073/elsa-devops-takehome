# syntax=docker/dockerfile:1
FROM python:3.13-slim AS build
WORKDIR /src
COPY app.py .
# Byte-compile in the build stage; the app has no third-party dependencies.
# -b writes app.pyc next to the source (not in __pycache__) so the runtime stage ships bytecode only.
RUN python -m compileall -b -q app.py && test -f app.pyc

FROM python:3.13-slim
ARG GIT_SHA=unknown
LABEL org.opencontainers.image.revision=$GIT_SHA \
      org.opencontainers.image.source="https://github.com/defa-ekky1073/elsa-devops-takehome"
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PORT=8080
# The app is stdlib-only: drop pip/setuptools (their vendored deps carried HIGH CVEs
# that the Trivy gate caught) so the runtime image has no package manager.
# Pull in fixed OS packages (glibc/openssl HIGH CVEs flagged by Trivy with fixes available).
RUN apt-get update && apt-get -y --no-install-recommends upgrade \
 && rm -rf /var/lib/apt/lists/*
RUN python -m pip uninstall -y pip setuptools wheel 2>/dev/null || true \
 && useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app
WORKDIR /app
COPY --from=build /src/app.pyc .
USER 10001
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD ["python","-c","import urllib.request;urllib.request.urlopen('http://127.0.0.1:8080/healthz')"]
CMD ["python", "app.pyc"]
