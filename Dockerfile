# Runtime image only: it copies an already compiled binary.
#
# The binaries are compiled by the workflow on a runner of their own
# architecture (`dart compile exe`) and handed to this build as
# build/lain_scrape_api-<arch>:
#
#   dart pub get
#   dart compile exe bin/lain_scrape_api.dart -o build/lain_scrape_api-amd64
#   docker build --platform linux/amd64 .
#
# Keeping compilation out of the image build means no Dart SDK is needed here
# and nothing has to be compiled under QEMU for the arm64 image.
#
# Debian rather than Alpine: a compiled executable links against glibc, which
# musl cannot load. `libsqlite3-0` ships `libsqlite3.so.0`; the server resolves
# that soname itself at boot.
FROM debian:bookworm-slim

ARG TARGETARCH=amd64

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY build/lain_scrape_api-${TARGETARCH} /app/lain_scrape_api
COPY README.md /app/README.md
COPY docs/ /app/docs/
COPY config.conf.example /app/config.conf.example

RUN chmod +x /app/lain_scrape_api \
    && mkdir -p /app/data

ENV PORT=8385
ENV DATA_DIR=/app/data
ENV API_KEY=admin@scrape
ENV CONFIG_FILE=/app/config.conf

EXPOSE 8385
VOLUME ["/app/data"]

ENTRYPOINT ["/app/lain_scrape_api"]
