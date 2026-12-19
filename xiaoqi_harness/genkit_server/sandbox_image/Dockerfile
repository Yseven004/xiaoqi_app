FROM node:24-bookworm-slim

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      python3 python3-pip python3-pil ca-certificates poppler-utils chromium-headless-shell \
      tesseract-ocr tesseract-ocr-chi-sim tesseract-ocr-eng \
      fontconfig fonts-noto-cjk latexmk texlive-lang-chinese texlive-xetex \
 && rm -rf /var/lib/apt/lists/* \
 && command -v xelatex >/dev/null \
 && command -v bash >/dev/null \
 && kpsewhich xeCJK.sty >/dev/null \
 && fc-match 'Noto Sans CJK SC' | grep -qi 'Noto Sans CJK SC' \
 && groupadd --gid 10001 sandbox \
 && useradd --uid 10001 --gid 10001 --create-home --home-dir /tmp/home --shell /usr/sbin/nologin sandbox \
 && mkdir -p /workspace \
 && chmod 0755 /workspace

COPY capture.cjs capture.test.cjs /opt/pi/
RUN npm install --prefix /opt/pi --ignore-scripts --no-audit --no-fund --save-exact playwright-core@1.58.2 \
 && npm cache clean --force \
 && command -v chromium-headless-shell >/dev/null \
 && node --check /opt/pi/capture.cjs

WORKDIR /workspace
ENV HOME=/tmp/home \
    TMPDIR=/tmp \
    PYTHONUSERBASE=/tmp/.python \
    PATH=/tmp/.python/bin:/usr/local/bin:/usr/bin:/bin \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONNOUSERSITE=0 \
    NPM_CONFIG_CACHE=/tmp/.npm \
    XDG_CACHE_HOME=/tmp

USER 10001:10001
# Smoke-test the exact browser with local fixtures before exporting the image.
RUN --network=none node --test /opt/pi/capture.test.cjs
