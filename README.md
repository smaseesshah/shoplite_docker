# ShopLite

ShopLite is a small containerized storefront for trying out a multi-service
application locally. It lists seeded products and stock, places orders, and
shows recent orders. It is not configured as a public production deployment.

## Services

| Service | Build context | Container port | Responsibility |
| --- | --- | ---: | --- |
| Proxy | `proxy/` | 80 | Accepts the configured host name and forwards requests to the frontend. Unknown hosts are rejected. |
| Frontend | `frontend/` | 8080 | Serves the React app and proxies its `/api/...` requests to the backend services. |
| Catalog | `catalog-service/` | 3000 | Node.js and Express API; owns products. |
| Inventory | `inventory-service/` | 8081 | Go API; owns stock and handles reservations. |
| Orders | `order-service/` | 8082 | Java 21 and Spring Boot API; coordinates orders. |
| PostgreSQL | `postgres:17.12-alpine3.25` | 5432 | Shared local database for products, stock, and orders. |

The request path is:

```text
Browser -> proxy:80 -> frontend:8080 -> catalog:3000
                                     -> inventory:8081
                                     -> orders:8082 -> PostgreSQL:5432
```

The order service also calls catalog to get the product price and inventory
to reserve stock. An unknown product returns `400`; unavailable stock returns
`409`. If saving the order fails after a reservation, the order service asks
inventory to release the reserved quantity.

## Configuration

Copy [`.env.example`](.env.example) to `.env` and replace the example database
password before starting the containers. The values in `.env.example` are for
a local Docker network: backend services resolve PostgreSQL by the container
name `postgres`.
Do not commit `.env` or use the example password for a deployed environment.

`SERVER_NAME` is the host name accepted by the proxy. The provided value is
`shoplite.test`; requests with other host names are rejected by the proxy's
default server.

## Build and run with Docker

The Bash scripts are intended for Linux hosts such as EC2. There is no Docker
Compose file. Copy [`.env.example`](.env.example) to `.env`, change the sample
database password, and set `SERVER_NAME` to the host name you will use.

From the repository root, build all five application images with the same tag.
`TAG` defaults to the current application version, `1.0.0`:

```bash
TAG="${TAG:-1.0.0}"
docker build -t "catalog:$TAG" ./catalog-service
docker build -t "inventory:$TAG" ./inventory-service
docker build -t "orders:$TAG" ./order-service
docker build -t "frontend:$TAG" ./frontend
docker build -t "proxy-gateway:$TAG" ./proxy
```

Start the stack:

```bash
./scripts/up.sh
```

`up.sh` creates `edge-net`, `frontend-net`, and the internal `backend-net`
when missing, and creates the persistent `pgdata` volume when missing. It
replaces the six named containers and starts them in dependency order:
PostgreSQL, catalog and inventory, orders, frontend, then proxy. Each container
uses the `unless-stopped` restart policy. The script waits up to 60 seconds
for each healthcheck; if a container becomes unhealthy or times out, it prints
the last 20 log lines and exits. Only the proxy publishes a host port (`80`).

To run a different image tag, build all five images with that tag and pass it
to the script:

```bash
TAG=v1 ./scripts/up.sh
```

The frontend listens on `8080` inside the `frontend-net`; the proxy listens
on `80` and forwards to it. The `.env.example` host is `shoplite.test`. Point
that name at the EC2 host in your client machine's hosts file, then browse to
`http://shoplite.test`.

Stop and remove the containers and networks while preserving database data:

```bash
./scripts/down.sh
```

To also delete the PostgreSQL data volume, opt in explicitly:

```bash
./scripts/down.sh --purge
```

The database initializer runs only when PostgreSQL initializes an empty
`pgdata` volume. The image is pinned to the latest PostgreSQL 17 patch to keep
existing volume data compatible; moving to PostgreSQL 18 requires a database
upgrade or dump-and-restore first.

## API

| Service | Endpoint |
| --- | --- |
| Catalog | `GET /health`, `GET /products`, `GET /products/:id`, `POST /products` |
| Inventory | `GET /health`, `GET /stock/:productId`, `POST /stock/reserve`, `POST /stock/release` |
| Orders | `GET /health`, `GET /orders`, `POST /orders` |

Create an order with:

```json
{"productId":1,"quantity":2}
```

The order response includes the product ID, quantity, calculated total, and
creation time. The frontend displays prices in INR.

## Local development without Docker

Requirements: PostgreSQL 17.12, Node.js 26.15.0, Go 1.26.12, Java 21, and
Maven 3.9.16.
Create a local database named `shopdb` owned by user `shop`, then apply
`db/init.sql`. In each backend's PowerShell terminal, set the database
connection variables (use your local password):

```powershell
$env:DB_HOST = "localhost"
$env:DB_PORT = "5432"
$env:DB_NAME = "shopdb"
$env:DB_USER = "shop"
$env:DB_PASSWORD = "your-local-password"
```

Run each service in its own terminal from the repository root:

```powershell
cd .\catalog-service
npm ci
npm start
```

```powershell
cd .\inventory-service
go run .
```

```powershell
$env:CATALOG_URL = "http://localhost:3000"
$env:INVENTORY_URL = "http://localhost:8081"
cd .\order-service
mvn spring-boot:run
```

```powershell
cd .\frontend
npm ci
npm run dev
```

The Vite development server proxies `/api/...` to the local backend ports.
