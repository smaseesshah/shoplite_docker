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

If `.env` does not exist, copy [`.env.example`](.env.example) to `.env`.
Otherwise, keep your existing `.env` and add or update the required entries
yourself. Replace the example database password before starting the containers.
The values in `.env.example` are for a local Docker network: backend services
resolve PostgreSQL by the container name `postgres`.
Do not commit `.env` or use the example password for a deployed environment.

`SERVER_NAME` is the host name accepted by the proxy. The provided value is
`shoplite.test`; requests with other host names are rejected by the proxy's
default server.

## Build and run with Docker

The Bash scripts are intended for Linux hosts such as EC2. There is no Docker
Compose file. Configure `.env` as described above, change the sample database
password, and set `SERVER_NAME` to the host name you will use.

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

## Push images to Amazon ECR

[`scripts/push-to-ecr.sh`](scripts/push-to-ecr.sh) builds and pushes the five
ShopLite application images: catalog, inventory, orders, frontend, and proxy.
PostgreSQL is not copied to ECR; it remains the versioned official
`postgres:17.12-alpine3.25` image pulled from Docker Hub.

### Configure Docker and AWS

1. Use Bash on Linux/EC2 (or WSL), [Docker Engine](https://docs.docker.com/engine/install/),
   [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html),
   and Git. Start Docker and verify the daemon is reachable:

   ```bash
   sudo systemctl start docker
   docker version
   docker info
   ```

   If your user does not have permission to access Docker, use the appropriate
   host setup or run Docker commands with `sudo`.
2. Configure AWS credentials without putting access keys in `.env`.
   On EC2, attach an IAM instance role to the instance. For local use, configure
   AWS IAM Identity Center and select the profile:

   ```bash
   aws configure sso
   aws sso login --profile shoplite
   export AWS_PROFILE=shoplite
   aws sts get-caller-identity
   ```

   The identity's 12-digit account ID must match `AWS_ACCOUNT_ID` in `.env`.
3. If you have not created `.env`, copy the example and edit it. If `.env`
   already exists, preserve it and add/update these entries without overwriting
   its database settings:

   ```dotenv
   AWS_REGION=us-east-1
   AWS_ACCOUNT_ID=123456789012
   ECR_REPOSITORY_PREFIX=shoplite
   IMAGE_TAG=auto
   DOCKER_PLATFORM=linux/amd64
   CATALOG_IMAGE_NAME=catalog
   INVENTORY_IMAGE_NAME=inventory
   ORDERS_IMAGE_NAME=orders
   FRONTEND_IMAGE_NAME=frontend
   PROXY_IMAGE_NAME=proxy-gateway
   ```

   Replace the example account ID and region with your AWS values. `IMAGE_TAG=auto`
   uses the current Git commit SHA; commit the code you intend to publish first.
   The script refuses automatic tagging when the Git checkout has uncommitted
   changes. Choose an explicit unique tag if you intentionally need to publish
   an uncommitted working tree.
   You can instead set a unique tag such as `v1.0.1`. ECR tags are made immutable,
   so use a new tag for new code. Keep `linux/amd64` for most EC2 instances; use
   `linux/arm64` for Graviton instances.

The script checks Docker access and the active AWS account, logs Docker into
ECR, creates missing repositories, enables scan-on-push and immutable tags,
builds the images for `DOCKER_PLATFORM`, then pushes them. New repositories use
AES-256 encryption. The AWS identity needs `sts:GetCallerIdentity`,
`ecr:GetAuthorizationToken`, `ecr:DescribeRepositories`, `ecr:CreateRepository`,
`ecr:PutImageTagMutability`, `ecr:PutImageScanningConfiguration`,
`ecr:DescribeImages`, `ecr:BatchCheckLayerAvailability`,
`ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`,
`ecr:CompleteLayerUpload`, and `ecr:PutImage`. `ecr:GetAuthorizationToken`
requires `Resource: "*"`.

### Build and push

From the repository root, run:

```bash
./scripts/push-to-ecr.sh
```

The script prints the tag and each ECR image URI. Verify the pushed tags in the
AWS Console or with the AWS CLI, replacing the region and prefix:

```bash
aws ecr describe-images \
  --region us-east-1 \
  --repository-name shoplite/catalog \
  --query 'imageDetails[].imageTags[]' \
  --output table
```

Repeat with `inventory`, `orders`, `frontend`, and `proxy`. On the EC2 host that
will run the application, attach an IAM role with ECR pull access, configure
the same region/account/prefix values, and use the exact tag printed by the
push script:

```bash
AWS_REGION=us-east-1
AWS_ACCOUNT_ID=123456789012
ECR_REPOSITORY_PREFIX=shoplite
IMAGE_TAG=paste-the-tag-printed-by-the-push-script
ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"

aws ecr get-login-password --region "$AWS_REGION" |
  docker login --username AWS --password-stdin "$ECR_REGISTRY"

for mapping in "catalog catalog" "inventory inventory" "orders orders" \
  "frontend frontend" "proxy proxy-gateway"; do
  read -r repository local_name <<< "$mapping"
  remote_image="${ECR_REGISTRY}/${ECR_REPOSITORY_PREFIX}/${repository}:${IMAGE_TAG}"
  docker pull "$remote_image"
  docker tag "$remote_image" "${local_name}:${IMAGE_TAG}"
done

TAG="$IMAGE_TAG" ./scripts/up.sh
```

Change the example account, region, prefix, and tag to the values used when
pushing. If you customized the local image names in `.env`, update the
`local_name` values in the loop to match. The startup script still requires the
application `.env` file and uses its database settings.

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
