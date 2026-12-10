#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
case "$SCRIPT_PATH" in
  */*) ;;
  *) SCRIPT_PATH="./$SCRIPT_PATH" ;;
esac
SCRIPT_DIR="$(cd -- "${SCRIPT_PATH%/*}" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env"

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

if [[ "${1:-}" == "--help" ]]; then
  printf 'Usage: %s\n' "$0"
  printf 'Build and push the five ShopLite application images to Amazon ECR.\n'
  exit 0
fi

[[ "$#" -eq 0 ]] || fail "Unknown argument: $1"
[[ -f "$ENV_FILE" ]] || fail "Missing $ENV_FILE. Copy .env.example to .env and configure it."

command -v aws >/dev/null 2>&1 || fail "AWS CLI v2 is required."
command -v docker >/dev/null 2>&1 || fail "Docker is required."
command -v git >/dev/null 2>&1 || fail "Git is required."
docker info >/dev/null 2>&1 || fail "Docker is not running or the current user cannot access its daemon."

load_ecr_config() {
  local line key value first last

  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" == *=* ]] || fail "Invalid .env entry. Expected KEY=VALUE."

    key="${line%%=*}"
    key="${key//[[:space:]]/}"
    case "$key" in
      AWS_REGION|AWS_ACCOUNT_ID|ECR_REPOSITORY_PREFIX|IMAGE_TAG|DOCKER_PLATFORM|CATALOG_IMAGE_NAME|INVENTORY_IMAGE_NAME|ORDERS_IMAGE_NAME|FRONTEND_IMAGE_NAME|PROXY_IMAGE_NAME)
        value="${line#*=}"
        if (( ${#value} >= 2 )); then
          first="${value:0:1}"
          last="${value: -1}"
          if [[ ( "$first" == '"' && "$last" == '"' ) || ( "$first" == "'" && "$last" == "'" ) ]]; then
            value="${value:1:${#value}-2}"
          fi
        fi
        if [[ -z "${!key:-}" ]]; then
          printf -v "$key" '%s' "$value"
        fi
        ;;
    esac
  done < "$ENV_FILE"
}

load_ecr_config

[[ -n "${AWS_REGION:-}" ]] || fail "Set AWS_REGION in .env."
[[ "$AWS_REGION" =~ ^[a-z0-9-]+$ ]] || fail "Invalid AWS_REGION: $AWS_REGION"
[[ "${AWS_ACCOUNT_ID:-}" =~ ^[0-9]{12}$ ]] || fail "AWS_ACCOUNT_ID must be a 12-digit account ID."
[[ -n "${ECR_REPOSITORY_PREFIX:-}" ]] || fail "Set ECR_REPOSITORY_PREFIX in .env."
[[ "$ECR_REPOSITORY_PREFIX" =~ ^[a-z0-9]+([._/-][a-z0-9]+)*$ ]] || fail "Invalid ECR_REPOSITORY_PREFIX: $ECR_REPOSITORY_PREFIX"

IMAGE_TAG="${IMAGE_TAG:-auto}"
DOCKER_PLATFORM="${DOCKER_PLATFORM:-linux/amd64}"
CATALOG_IMAGE_NAME="${CATALOG_IMAGE_NAME:-catalog}"
INVENTORY_IMAGE_NAME="${INVENTORY_IMAGE_NAME:-inventory}"
ORDERS_IMAGE_NAME="${ORDERS_IMAGE_NAME:-orders}"
FRONTEND_IMAGE_NAME="${FRONTEND_IMAGE_NAME:-frontend}"
PROXY_IMAGE_NAME="${PROXY_IMAGE_NAME:-proxy-gateway}"

[[ "$DOCKER_PLATFORM" =~ ^[a-z0-9]+/[a-z0-9]+(/[a-z0-9]+)?$ ]] || fail "Invalid DOCKER_PLATFORM: $DOCKER_PLATFORM"

for image_name in \
  "$CATALOG_IMAGE_NAME" \
  "$INVENTORY_IMAGE_NAME" \
  "$ORDERS_IMAGE_NAME" \
  "$FRONTEND_IMAGE_NAME" \
  "$PROXY_IMAGE_NAME"; do
  [[ "$image_name" =~ ^[a-z0-9]+([._/-][a-z0-9]+)*$ ]] || fail "Invalid local image name: $image_name"
done

GIT_SHA="$(git -C "$ROOT_DIR" rev-parse --verify HEAD 2>/dev/null)" || fail "Run this script from a Git checkout."
if [[ "$IMAGE_TAG" == "auto" ]]; then
  if [[ -n "$(git -C "$ROOT_DIR" status --porcelain --untracked-files=normal)" ]]; then
    fail "Commit your changes before using IMAGE_TAG=auto, or choose a unique explicit IMAGE_TAG."
  fi
  IMAGE_TAG="$GIT_SHA"
fi
[[ "$IMAGE_TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || fail "Invalid IMAGE_TAG: $IMAGE_TAG"

ECR_REGISTRY="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
LOCAL_IMAGES=(
  "$CATALOG_IMAGE_NAME"
  "$INVENTORY_IMAGE_NAME"
  "$ORDERS_IMAGE_NAME"
  "$FRONTEND_IMAGE_NAME"
  "$PROXY_IMAGE_NAME"
)
REPOSITORIES=(
  "$ECR_REPOSITORY_PREFIX/catalog"
  "$ECR_REPOSITORY_PREFIX/inventory"
  "$ECR_REPOSITORY_PREFIX/orders"
  "$ECR_REPOSITORY_PREFIX/frontend"
  "$ECR_REPOSITORY_PREFIX/proxy"
)
BUILD_CONTEXTS=(
  "$ROOT_DIR/catalog-service"
  "$ROOT_DIR/inventory-service"
  "$ROOT_DIR/order-service"
  "$ROOT_DIR/frontend"
  "$ROOT_DIR/proxy"
)

for repository in "${REPOSITORIES[@]}"; do
  (( ${#repository} <= 256 )) || fail "ECR repository name is longer than 256 characters: $repository"
done

CALLER_ACCOUNT="$(aws sts get-caller-identity --region "$AWS_REGION" --query Account --output text --no-cli-pager)" \
  || fail "Could not identify the active AWS credentials. Configure an AWS profile or EC2 instance role."
[[ "$CALLER_ACCOUNT" == "$AWS_ACCOUNT_ID" ]] || fail "Active AWS account ($CALLER_ACCOUNT) does not match AWS_ACCOUNT_ID ($AWS_ACCOUNT_ID)."

printf 'ShopLite ECR image push\n'
printf 'Region   : %s\n' "$AWS_REGION"
printf 'Registry : %s\n' "$ECR_REGISTRY"
printf 'Platform : %s\n' "$DOCKER_PLATFORM"
printf 'Tag      : %s\n' "$IMAGE_TAG"
printf 'Commit   : %s\n' "$GIT_SHA"

printf 'Logging in to ECR...\n'
aws ecr get-login-password --region "$AWS_REGION" --no-cli-pager |
  docker login --username AWS --password-stdin "$ECR_REGISTRY"

ensure_repository() {
  local repository="$1"
  local details tag_mutability scan_on_push

  if details="$(aws ecr describe-repositories \
    --region "$AWS_REGION" \
    --repository-names "$repository" \
    --query 'repositories[0].[imageTagMutability,imageScanningConfiguration.scanOnPush]' \
    --output text \
    --no-cli-pager 2>/dev/null)"; then
    read -r tag_mutability scan_on_push <<< "$details"
    if [[ "$tag_mutability" != "IMMUTABLE" ]]; then
      aws ecr put-image-tag-mutability \
        --region "$AWS_REGION" \
        --repository-name "$repository" \
        --image-tag-mutability IMMUTABLE \
        --no-cli-pager >/dev/null
    fi
    if [[ "$scan_on_push" != "True" && "$scan_on_push" != "true" ]]; then
      aws ecr put-image-scanning-configuration \
        --region "$AWS_REGION" \
        --repository-name "$repository" \
        --image-scanning-configuration scanOnPush=true \
        --no-cli-pager >/dev/null
    fi
    return
  fi

  aws ecr create-repository \
    --region "$AWS_REGION" \
    --repository-name "$repository" \
    --image-tag-mutability IMMUTABLE \
    --image-scanning-configuration scanOnPush=true \
    --encryption-configuration encryptionType=AES256 \
    --no-cli-pager >/dev/null
  printf 'Created ECR repository %s\n' "$repository"
}

for repository in "${REPOSITORIES[@]}"; do
  ensure_repository "$repository"
done

printf 'Building application images...\n'
for index in "${!LOCAL_IMAGES[@]}"; do
  docker build \
    --pull \
    --platform "$DOCKER_PLATFORM" \
    --tag "${LOCAL_IMAGES[$index]}:$IMAGE_TAG" \
    "${BUILD_CONTEXTS[$index]}"
done

printf 'Pushing application images...\n'
for index in "${!LOCAL_IMAGES[@]}"; do
  local_image="${LOCAL_IMAGES[$index]}:$IMAGE_TAG"
  ecr_image="${ECR_REGISTRY}/${REPOSITORIES[$index]}:$IMAGE_TAG"

  if aws ecr describe-images \
    --region "$AWS_REGION" \
    --repository-name "${REPOSITORIES[$index]}" \
    --image-ids "imageTag=$IMAGE_TAG" \
    --query 'imageDetails[0].imageDigest' \
    --output text \
    --no-cli-pager >/dev/null 2>&1; then
    printf 'Already present (immutable tag), skipping %s\n' "$ecr_image"
    continue
  fi

  docker tag "$local_image" "$ecr_image"
  docker push "$ecr_image"
done

printf 'All images are available in ECR with tag %s.\n' "$IMAGE_TAG"
