#!/usr/bin/env bash
# Builds the image from the repo's Dockerfile, pushes it to ECR tagged with the commit,
# and rolls the ECS service onto it. Run from a clean checkout of what you want live.
# Usage: infra/deploy.sh [--push-only]   (needs aws, docker, terraform, python3)
# --push-only builds and pushes without touching ECS: use it once on a fresh setup,
# before the first full terraform apply creates the service.
set -euo pipefail
cd "$(dirname "$0")"
REGION=$(terraform output -raw region)
REPO=$(terraform output -raw ecr_repository_url)
CLUSTER=$(terraform output -raw ecs_cluster)
SERVICE=$(terraform output -raw ecs_service)
cd ..

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  echo "Uncommitted changes: commit first, so the image tag names exactly what is running." >&2
  exit 1
fi
TAG=$(git rev-parse --short=12 HEAD)

echo "== Build $REPO:$TAG (linux/arm64)"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${REPO%%/*}"
docker build --platform linux/arm64 -t "$REPO:$TAG" -t "$REPO:latest" .
docker push "$REPO:$TAG"
docker push "$REPO:latest"
if [ "${1:-}" = "--push-only" ]; then echo "== Pushed $TAG"; exit 0; fi

echo "== Register a task definition revision with the new image"
CURRENT=$(aws ecs describe-services --region "$REGION" --cluster "$CLUSTER" --services "$SERVICE" \
  --query 'services[0].taskDefinition' --output text)
aws ecs describe-task-definition --region "$REGION" --task-definition "$CURRENT" --query taskDefinition \
  | python3 -c '
import json, sys
td = json.load(sys.stdin)
image = sys.argv[1]
for c in td["containerDefinitions"]:
    if c["name"] == "app":
        c["image"] = image
keep = ["family", "taskRoleArn", "executionRoleArn", "networkMode", "containerDefinitions", "volumes",
        "placementConstraints", "requiresCompatibilities", "cpu", "memory", "runtimePlatform"]
print(json.dumps({k: td[k] for k in keep if k in td}))' "$REPO:$TAG" > /tmp/crossbook-taskdef.$$.json
NEW=$(aws ecs register-task-definition --region "$REGION" --cli-input-json "file:///tmp/crossbook-taskdef.$$.json" \
  --query 'taskDefinition.taskDefinitionArn' --output text)
rm -f /tmp/crossbook-taskdef.$$.json
echo "$NEW"

echo "== Roll the service (old task stops first, so expect a minute or two of downtime)"
aws ecs update-service --region "$REGION" --cluster "$CLUSTER" --service "$SERVICE" \
  --task-definition "$NEW" --query 'service.deployments[0].rolloutState' --output text
aws ecs wait services-stable --region "$REGION" --cluster "$CLUSTER" --services "$SERVICE"
echo "== Deployed $TAG"
