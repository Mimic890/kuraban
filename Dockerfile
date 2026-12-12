FROM --platform=$BUILDPLATFORM node:25-alpine3.23 AS frontend-builder

WORKDIR /app/frontend

COPY frontend/package.json frontend/package-lock.json* ./

RUN --mount=type=cache,target=/root/.npm \
    npm ci

COPY frontend/ .

RUN npm run build

FROM --platform=$BUILDPLATFORM golang:1.26.10-alpine3.23 AS backend-builder

ARG TARGETOS
ARG TARGETARCH

WORKDIR /app

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    go install github.com/swaggo/swag/cmd/swag@v1.16.6

COPY backend/go.mod backend/go.sum ./

RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download

COPY backend .

ARG VERSION=dev

RUN --mount=type=cache,target=/root/.cache/go-build \
    swag init

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} go build -a -installsuffix cgo -ldflags "-X main.version=${VERSION}" -o kuraban .

FROM alpine:3.23.3

WORKDIR /app

# APK_REFRESH is set to the CI run id so the apk layer is never restored from
# the build cache: package updates in the Alpine branch must reach the image.
ARG APK_REFRESH=0

RUN echo "apk refresh: ${APK_REFRESH}" && \
    apk --no-cache upgrade && \
    apk --no-cache add ca-certificates wget

RUN addgroup -g 1000 kuraban && \
    adduser -D -u 1000 -G kuraban kuraban && \
    mkdir -p /app/data && \
    chown -R kuraban:kuraban /app/data

COPY --from=backend-builder --chown=kuraban:kuraban /app/kuraban .
COPY --from=frontend-builder --chown=kuraban:kuraban /app/frontend/dist ./frontend/dist
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 755 /usr/local/bin/docker-entrypoint.sh

USER kuraban:kuraban

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://localhost:8080/health || exit 1

ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["./kuraban"]
