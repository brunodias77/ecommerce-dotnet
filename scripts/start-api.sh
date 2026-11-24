#!/usr/bin/env bash

set -e

# Descobre a raiz do projeto mesmo quando o script e executado de outra pasta.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SOLUTION="$PROJECT_DIR/Ecommerce.sln"
PROJECT="$PROJECT_DIR/src/Api/Api.csproj"
API_PORT="${API_PORT:-5247}"

CONTAINERS=(
  "ecommerce-postgres"
  "ecommerce-rabbitmq"
  "ecommerce-redis"
)

echo "1/3 - Verificando os containers..."

if ! docker info > /dev/null 2>&1; then
  echo "Erro: o Docker nao esta em execucao."
  exit 1
fi

for CONTAINER in "${CONTAINERS[@]}"; do
  if ! docker inspect "$CONTAINER" > /dev/null 2>&1; then
    echo "Erro: o container $CONTAINER nao existe."
    echo "Execute: docker compose -f $PROJECT_DIR/docker/docker-compose.yaml up -d"
    exit 1
  fi

  STATUS="$(docker inspect --format '{{.State.Status}}' "$CONTAINER")"
  # Container sem healthcheck vira "sem-healthcheck" em vez de derrubar o script.
  HEALTH="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}sem-healthcheck{{end}}' "$CONTAINER")"

  if [ "$STATUS" != "running" ] || [ "$HEALTH" != "healthy" ]; then
    echo "Erro: o container $CONTAINER nao esta pronto. Status: $STATUS, saude: $HEALTH."
    exit 1
  fi

  echo "OK - $CONTAINER"
done

echo "2/3 - Executando todos os testes..."

if ! dotnet test "$SOLUTION"; then
  echo "Erro: existem testes com falha. A API nao sera iniciada."
  exit 1
fi

if lsof -nP -iTCP:"$API_PORT" -sTCP:LISTEN > /dev/null 2>&1; then
  echo "Erro: a porta $API_PORT ja esta sendo usada por outro processo:"
  lsof -nP -iTCP:"$API_PORT" -sTCP:LISTEN
  echo "Encerre o processo ou escolha outra porta."
  echo "Exemplo: API_PORT=5248 ./scripts/start-api.sh"
  exit 1
fi

echo "3/3 - Todos os testes passaram. Iniciando a API..."
echo "Endereco: http://localhost:$API_PORT"

export ASPNETCORE_ENVIRONMENT="${ASPNETCORE_ENVIRONMENT:-Development}"
export ASPNETCORE_URLS="http://localhost:$API_PORT"

exec dotnet run \
  --project "$PROJECT" \
  --no-launch-profile   # ignora o launchSettings.json; a porta vem de ASPNETCORE_URLS
