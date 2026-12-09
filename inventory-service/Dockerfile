FROM golang:1.26-alpine AS builder
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w" -o /service .

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=builder /service /service
EXPOSE 8081
HEALTHCHECK --interval=30s --timeout=3s --retries=3 CMD ["/service", "-healthcheck"]
ENTRYPOINT ["/service"]