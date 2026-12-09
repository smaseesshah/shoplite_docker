FROM golang:1.26.12-alpine3.25 AS builder
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /service .

FROM gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5
COPY --from=builder /service /service
EXPOSE 8081
HEALTHCHECK --interval=30s --timeout=3s --retries=3 CMD ["/service", "-healthcheck"]
ENTRYPOINT ["/service"]