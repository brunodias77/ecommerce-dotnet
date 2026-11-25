#!/usr/bin/env bash

# Cria uma migration nova do EF Core (so cria o arquivo; quem aplica no banco e o migration.sh).
# Uso:     ./scripts/new-migration.sh NomeDaMigration
# Exemplo: ./scripts/new-migration.sh AddOutbox

set -e

# Descobre a raiz do projeto mesmo quando o script e executado de outra pasta.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT="$PROJECT_DIR/src/Infrastructure/Infrastructure.csproj"   # onde ficam as migrations
STARTUP_PROJECT="$PROJECT_DIR/src/Api/Api.csproj"                  # quem monta o DbContext
MIGRATIONS_DIR="$PROJECT_DIR/src/Infrastructure/Migrations"
NAME="$1"

cd "$PROJECT_DIR"

if [ -z "$NAME" ]; then
  echo "Erro: falta o nome da migration."
  echo "Uso: ./scripts/new-migration.sh NomeDaMigration"
  echo "Exemplo: ./scripts/new-migration.sh AddOutbox"
  exit 1
fi

# O nome vira o nome de uma classe C#: PascalCase, so letras e numeros (ex.: AddOutbox).
if [[ ! "$NAME" =~ ^[A-Z][A-Za-z0-9]*$ ]]; then
  echo "Erro: '$NAME' nao e um nome valido."
  echo "Use PascalCase, so letras e numeros, comecando com maiuscula. Ex.: AddOutbox, AddOrders."
  exit 1
fi

# Dois arquivos com a mesma classe nao compilam.
if ls "$MIGRATIONS_DIR"/*_"$NAME".cs > /dev/null 2>&1; then
  echo "Erro: ja existe uma migration chamada $NAME:"
  ls "$MIGRATIONS_DIR"/*_"$NAME".cs
  echo "Escolha outro nome."
  exit 1
fi

echo "1/3 - Restaurando ferramentas e compilando..."
dotnet tool restore > /dev/null
dotnet build "$STARTUP_PROJECT" -v q --nologo

echo "2/3 - Conferindo se o modelo mudou desde a ultima migration..."
# Este comando termina com sucesso quando NAO ha mudancas. Nesse caso, a migration sairia vazia.
if dotnet ef migrations has-pending-model-changes --no-build \
     --project "$PROJECT" --startup-project "$STARTUP_PROJECT" --context ApplicationDbContext > /dev/null 2>&1; then
  echo "Nada mudou no modelo desde a ultima migration: nao ha o que criar."
  echo "Mudou uma entidade ou um IEntityTypeConfiguration e esperava algo? Confira se salvou os arquivos."
  exit 1
fi

echo "3/3 - Criando a migration $NAME..."
dotnet ef migrations add "$NAME" --no-build \
  --project "$PROJECT" \
  --startup-project "$STARTUP_PROJECT" \
  --context ApplicationDbContext

CREATED="$(ls "$MIGRATIONS_DIR"/*_"$NAME".cs | grep -v Designer)"

echo ""
echo "Migration criada: ${CREATED#"$PROJECT_DIR"/}"
echo ""
echo "Proximos passos:"
echo "  1. Abra o arquivo e confira o metodo Up: ele deve ter so o que voce mudou."
echo "  2. Aplique no banco: ./scripts/migration.sh"
echo ""
echo "Se algo estiver errado, desfaca (so funciona antes de aplicar no banco):"
echo "  dotnet ef migrations remove --project src/Infrastructure/Infrastructure.csproj --startup-project src/Api/Api.csproj"
