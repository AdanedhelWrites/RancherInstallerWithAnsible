# Lint / syntax-check araclari (scripts/lint.sh ve CI tarafindan kullanilir)
FROM python:3.12-slim

RUN apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends git shellcheck openssh-client \
    && rm -rf /var/lib/apt/lists/*

RUN pip install --no-cache-dir "ansible>=10,<11" "ansible-lint>=24.9,<25"

WORKDIR /work
