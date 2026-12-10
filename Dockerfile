# syntax=docker/dockerfile:1
# xtv web：TVBox 解析引擎（Java）+ 网页播放器，一条镜像搞定
#   端口 8080 → 网页 / 管理源；内部 8765 解析引擎、9978 播放代理（不对外暴露）

FROM golang:1.22-alpine AS build
WORKDIR /src
COPY server/ ./
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags "-s -w" -o /out/xtvweb .

FROM eclipse-temurin:17-jre-jammy
LABEL org.opencontainers.image.title="xtv-web" \
      org.opencontainers.image.description="TVBox 网页版：自带解析引擎，不内置任何源" \
      org.opencontainers.image.source="https://github.com/mlx48/xtv"

RUN apt-get update && apt-get install -y --no-install-recommends curl tini \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY sidecar/xtvd.jar /app/xtvd.jar
COPY sidecar/lib /app/lib
COPY sidecar/guard /app/guard
COPY --from=build /out/xtvweb /app/xtvweb
COPY docker/entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/xtvweb /app/entrypoint.sh && mkdir -p /data

ENV XTV_DATA=/data \
    XTVD_BASE=http://127.0.0.1:8765 \
    XTVD_PROXY=http://127.0.0.1:9978 \
    PORT=8080 \
    JAVA_OPTS="-Xms128m -Xmx768m -Xverify:none"

VOLUME ["/data"]
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=25s \
  CMD curl -fsS "http://127.0.0.1:${PORT}/api/state" >/dev/null || exit 1

ENTRYPOINT ["/usr/bin/tini", "--", "/app/entrypoint.sh"]