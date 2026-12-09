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
| PostgreSQL | `postgres:17-alpine` | 5432 | Shared local database for products, stock, and orders. |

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

## Build images

Run these commands from the repository root. Each service has its own build
context and `.dockerignore`.

```powershell
docker build -t shoplite/catalog:local ./catalog-service
docker build -t shoplite/inventory:local ./inventory-service
docker build -t shoplite/orders:local ./order-service
docker build -t shoplite/frontend:local ./frontend
docker build -t shoplite/proxy:local ./proxy
```

The backend and frontend images use multi-stage builds so build tools and
development dependencies are not copied into their runtime images. The
catalog image installs production npm dependencies only. Catalog, inventory,
orders, and frontend run as non-root users; the proxy uses the Nginx image's
default process configuration.

## Run locally with Docker (PowerShell)

There is currently no Docker Compose file; these commands create the network
and containers directly. Make sure `.env` exists and has a non-example
password, then build the images using the commands above.

Create a network and persistent database volume, then start PostgreSQL with
the schema and sample data from `db/init.sql`:

```powershell
docker network create shoplite
docker volume create shoplite-db
$initSql = (Resolve-Path .\db\init.sql).Path
docker run -d --name postgres --network shoplite --env-file .env -p 5432:5432 `
  --mount "type=volume,source=shoplite-db,target=/var/lib/postgresql/data" `
  --mount "type=bind,source=$initSql,target=/docker-entrypoint-initdb.d/10-init.sql,readonly" `
  postgres:17-alpine
```

Wait for the database to accept connections:

```powershell
do {
  Start-Sleep -Seconds 2
  docker exec postgres pg_isready -U shop -d shopdb
} until ($LASTEXITCODE -eq 0)
```

Start the application services on the same network:

```powershell
docker run -d --name catalog --network shoplite --env-file .env shoplite/catalog:local
docker run -d --name inventory --network shoplite --env-file .env shoplite/inventory:local
docker run -d --name orders --network shoplite --env-file .env shoplite/orders:local
docker run -d --name frontend --network shoplite shoplite/frontend:local
docker run -d --name proxy --network shoplite --env-file .env -p 80:80 shoplite/proxy:local
```

The init SQL runs only when PostgreSQL initializes an empty data volume. The
`shoplite-db` volume preserves data when containers are removed.

To open the app in a browser, add this entry to your system hosts file:

```text
127.0.0.1 shoplite.test
```

Then visit `http://shoplite.test`. Alternatively, test without changing the
hosts file:

```powershell
curl.exe --resolve shoplite.test:80:127.0.0.1 http://shoplite.test/
curl.exe --resolve shoplite.test:80:127.0.0.1 http://shoplite.test/api/catalog/products
```

To stop and remove the containers while keeping database data:

```powershell
docker rm -f proxy frontend orders inventory catalog postgres
docker network rm shoplite
```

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

Requirements: PostgreSQL 17, Node.js 22 or newer, Go 1.26, Java 21, and Maven.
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
