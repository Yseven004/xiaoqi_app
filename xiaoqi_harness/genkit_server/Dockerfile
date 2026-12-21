FROM node:24-bookworm-slim AS compression-deps
WORKDIR /compression
COPY genkit_server/context_compression/package.json genkit_server/context_compression/package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY genkit_server/context_compression/compress.mjs ./

FROM dart:3.13.5 AS dart-deps
WORKDIR /app
COPY --from=compression-deps /usr/local/bin/node /usr/local/bin/node
COPY --from=compression-deps /compression /app/context_compression
COPY genkit_server/pubspec.yaml genkit_server/pubspec.lock ./
COPY genkit_server/pi_resources/pubspec.yaml ./pi_resources/
RUN dart pub get --no-precompile

FROM dart-deps AS test-deps
RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-venv \
 && rm -rf /var/lib/apt/lists/*
COPY genkit_server/bin/requirements-book-markitdown.txt /tmp/requirements-book-markitdown.txt
RUN python3 -m venv /opt/book-markitdown \
 && /opt/book-markitdown/bin/pip install --no-cache-dir --only-binary=:all: -r /tmp/requirements-book-markitdown.txt
COPY genkit_server/ ./
ENV XIAOQI_BOOK_MARKITDOWN_PYTHON=/opt/book-markitdown/bin/python XIAOQI_BOOK_MARKITDOWN_PATH=/app/bin/book_markitdown.py
FROM test-deps AS tests-dart-only
ARG DART_TEST_ARGS="--concurrency=1"
RUN bash test/support/run_server_tests.sh ${DART_TEST_ARGS}

FROM test-deps AS tests
ARG DART_TEST_ARGS="--concurrency=1"
RUN /opt/book-markitdown/bin/python test/test_book_markitdown.py \
 && dart analyze && bash test/support/run_server_tests.sh ${DART_TEST_ARGS}

FROM dart-deps AS build
COPY genkit_server/pi_resources/lib/ ./pi_resources/lib/
COPY genkit_server/lib/ ./lib/
COPY genkit_server/bin/ ./bin/
RUN dart build cli --target bin/server.dart --output /out \
 && dart build cli --target bin/verify_capability_chain.dart --output /probe \
 && dart build cli --target bin/verify_web_tools.dart --output /web-probe \
 && dart build cli --target bin/verify_stdio_runtime.dart --output /stdio-probe

FROM debian:bookworm-slim AS book-markitdown-deps
COPY --from=dart-deps /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN sed -i 's|http://deb.debian.org|https://deb.debian.org|g' /etc/apt/sources.list.d/debian.sources \
 && apt-get update && apt-get install -y --no-install-recommends ca-certificates python3 python3-venv \
 && rm -rf /var/lib/apt/lists/*
COPY genkit_server/bin/requirements-book-markitdown.txt /tmp/requirements-book-markitdown.txt
RUN python3 -m venv /opt/book-markitdown \
 && /opt/book-markitdown/bin/pip install --no-cache-dir --only-binary=:all: -r /tmp/requirements-book-markitdown.txt

FROM debian:bookworm-slim
COPY --from=compression-deps /usr/local/bin/node /usr/local/bin/node
COPY --from=compression-deps /compression /app/context_compression
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN sed -i 's|http://deb.debian.org|https://deb.debian.org|g' /etc/apt/sources.list.d/debian.sources \
 && apt-get update && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 curl python3 poppler-utils tesseract-ocr tesseract-ocr-eng tesseract-ocr-chi-sim && rm -rf /var/lib/apt/lists/* \
 && groupadd --gid 10001 xiaoqi && useradd --uid 10001 --gid 10001 --create-home --home-dir /run/xiaoqi --shell /usr/sbin/nologin xiaoqi \
 && mkdir -p /var/lib/xiaoqi && chown 10001:10001 /var/lib/xiaoqi
WORKDIR /app
COPY --from=build /out/bundle/ /app/
COPY --from=build /probe/bundle/bin/verify_capability_chain /app/bin/verify_capability_chain
COPY --from=build /probe/bundle/lib/ /app/lib/
COPY --from=build /web-probe/bundle/bin/verify_web_tools /app/bin/verify_web_tools
COPY --from=build /stdio-probe/bundle/bin/verify_stdio_runtime /app/bin/verify_stdio_runtime
COPY genkit_server/pi_resources/fonts/ /app/pi_resources/fonts/
COPY genkit_server/pi_resources/note_examples/ /app/pi_resources/note_examples/
COPY genkit_server/bin/docker_worker.py /app/docker_worker.py
COPY genkit_server/bin/prepare_dependencies.py /app/prepare_dependencies.py
COPY genkit_server/bin/book_markitdown.py /app/book_markitdown.py
COPY --from=book-markitdown-deps /opt/book-markitdown /opt/book-markitdown
ENV PORT=8080 MCP_PORT=8081 XIAOQI_DATA_DIR=/var/lib/xiaoqi SANDBOX_WORKER_PYTHON=/usr/bin/python3 SANDBOX_WORKER_PATH=/app/docker_worker.py PYTHONDONTWRITEBYTECODE=1 LD_LIBRARY_PATH=/app/lib
ENV XIAOQI_BOOK_MARKITDOWN_PYTHON=/opt/book-markitdown/bin/python XIAOQI_BOOK_MARKITDOWN_PATH=/app/book_markitdown.py
EXPOSE 8080 8081
USER 10001:10001
ENTRYPOINT ["/app/bin/server"]
