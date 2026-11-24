#!/usr/bin/env bash

set -e

# Descobre a raiz do projeto mesmo quando o script e executado de outra pasta.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT="$PROJECT_DIR/src/Infrastructure/Infrastructure.csproj"   # onde ficam as migrations
STARTUP_PROJECT="$PROJECT_DIR/src/Api/Api.csproj"                  # quem tem a connection string
MIGRATIONS_DIR="$PROJECT_DIR/src/Infrastructure/Migrations"

cd "$PROJECT_DIR"

# Sem o Postgres no ar, o dotnet ef so mostra um erro de conexao dificil de entender.
if ! docker inspect --format '{{.State.Health.Status}}' ecommerce-postgres 2>/dev/null | grep -q healthy; then
  echo "Erro: o container ecommerce-postgres nao esta rodando (ou ainda nao esta pronto)."
  echo "Execute: docker compose -f $PROJECT_DIR/docker/docker-compose.yaml up -d"
  exit 1
fi

# Sem nenhuma migration, o dotnet ef diz "Done" e parece que deu certo, mas nada foi criado.
if [ ! -d "$MIGRATIONS_DIR" ]; then
  echo "Erro: nenhuma migration encontrada em src/Infrastructure/Migrations."
  echo "Crie a primeira com:"
  echo "  dotnet ef migrations add InitialCreate --project src/Infrastructure --startup-project src/Api"
  exit 1
fi

echo "Restaurando ferramentas locais..."
dotnet tool restore

echo "Aplicando migrations pendentes..."

dotnet ef database update \
  --project "$PROJECT" \
  --startup-project "$STARTUP_PROJECT" \
  --context ApplicationDbContext

echo "Migrations aplicadas com sucesso."
