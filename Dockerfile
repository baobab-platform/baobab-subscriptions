# syntax=docker/dockerfile:1
# baobab-subscriptions: the Baobab Billing API (ADR-SUB-0001).
# Base images are pinned by tag and digest; never latest.

FROM maven:3.10.0-eclipse-temurin-27@sha256:a83dca2f65c72ace081f55a63231adbd6d88741caa4fdc68f7d5c9e450d1070c AS build
WORKDIR /src
COPY pom.xml ./
RUN mvn --batch-mode --no-transfer-progress dependency:go-offline
COPY src ./src
COPY src/test/resources/authority-contract-cases.json /authority-contract-cases.json
RUN mvn --batch-mode --no-transfer-progress -DskipTests package \
 && mkdir -p /app \
 && cp target/baobab-subscriptions-*.jar /app/baobab-subscriptions.jar \
 && cp -r target/lib /app/lib \
 && cd /app \
 && java -jar baobab-subscriptions.jar contract-self-test \
 && java -jar baobab-subscriptions.jar contract-conformance /authority-contract-cases.json

FROM eclipse-temurin:25-jre-noble@sha256:d9a39a23634650173f1e2bbc176227af9728587ecf0f4b62d53e9355cd7a19ab
ARG VERSION=0.0.0-dev
ARG REVISION=unknown
LABEL org.opencontainers.image.title="baobab-subscriptions" \
      org.opencontainers.image.description="Baobab headless subscription billing engine (Kill Bill adapter unqualified; dispatch disabled)" \
      org.opencontainers.image.source="https://github.com/baobab-platform/baobab-subscriptions" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.vendor="Baobab Platform"
# CVE-2026-84782 (HIGH): the pinned eclipse-temurin base ships openssl and
# libssl3t64 3.0.13-0ubuntu3.15; Ubuntu fixed it in 3.0.13-0ubuntu3.16.
# CVE-2026-111497 (HIGH): libbrotli1 1.1.0-2build2 must be upgraded to
# at least 1.1.0-2ubuntu0.1, without suppressing the container scan.
# Upgrade from the signed noble-security archive, and fail the build
# unless the installed version is at least the fixed one. Remove once the
# pinned base digest ships >= 3.0.13-0ubuntu3.16.
RUN set -eu; apt-get update; \
    apt-get install -y --no-install-recommends --only-upgrade libssl3t64 openssl libbrotli1; \
    for pkg in libssl3t64 openssl; do \
      version=$(dpkg-query -W -f '${Version}' "$pkg"); \
      dpkg --compare-versions "$version" ge 3.0.13-0ubuntu3.16 \
        || { echo "$pkg $version is older than the fixed 3.0.13-0ubuntu3.16" >&2; exit 1; }; \
    done; \
    brotli_version=$(dpkg-query -W -f '${Version}' libbrotli1); \
    dpkg --compare-versions "$brotli_version" ge 1.1.0-2ubuntu0.1 \
      || { echo "libbrotli1 $brotli_version predates fixed 1.1.0-2ubuntu0.1" >&2; exit 1; }; \
    rm -rf /var/lib/apt/lists/*
RUN groupadd --system --gid 10001 baobab \
 && useradd --system --uid 10001 --gid baobab --home-dir /app --shell /usr/sbin/nologin baobab
WORKDIR /app
COPY --from=build --chown=root:root /app /app
USER 10001:10001
EXPOSE 8080
ENV HTTP_PORT=8080
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=3 \
  CMD ["java", "-cp", "/app/baobab-subscriptions.jar", "com.baobabplatform.subscriptions.HealthCheck"]
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-XX:+ExitOnOutOfMemoryError", "-jar", "/app/baobab-subscriptions.jar"]
