# Passo 01 — Plano: base do projeto e Clean Architecture

**Spec:** [spec.md](spec.md) · **Decisões gerais:** [decisions.md](../../../decisions.md)

> ✅ Passo concluído. O tutorial original deste passo não foi guardado no git. Este plano foi
> **reconstruído** a partir do código e é um **mapa guiado**: para cada camada, o que tem lá, por quê,
> e os trechos que mais ensinam. O código completo está nos próprios arquivos do projeto. Releia
> este plano quando quiser lembrar "por que isso está aqui?".

---

## Visão geral

```
HTTP ──▶ Api (Controllers)            "garçom": traduz JSON ⇄ Input/Output e Error ⇄ status HTTP
           │ IUseCase<Input, Result<Output>>
           ▼
         Application (casos de uso)    "cozinheiro": o fluxo, só com interfaces
           │ IProductRepository, IUnitOfWork, IIdentityService
           ▼
         Domain (entidades)            "receita": regras e validação, sem nenhuma dependência
           ▲
         Infrastructure                "fornecedor": EF Core, Postgres, Identity (implementa as interfaces)
```

A regra de ouro: **as setas de dependência apontam para dentro**. O `Domain` não conhece ninguém. O
`Application` só conhece o `Domain`. A `Infrastructure` e a `Api` conhecem os dois. Por isso, no
passo do Outbox, foi possível trocar "publicar no RabbitMQ" por "gravar na tabela" sem tocar no caso
de uso.

**Termos novos:**

- **Clean Architecture**: separar o código em camadas em que as regras de negócio não dependem de
  banco, framework ou HTTP.
- **Caso de uso**: uma ação do sistema ("cadastrar produto"), com começo, meio e fim.
- **Repositório**: quem sabe buscar e guardar uma entidade. O caso de uso só vê a interface.
- **Unit of Work**: junta tudo o que os repositórios anotaram e grava de uma vez (o "caixa do
  supermercado").
- **Result pattern**: em vez de lançar exceção para erro esperado (SKU repetido), o método devolve
  "deu certo com este valor" ou "deu errado com estes erros".
- **Notification pattern**: juntar **todos** os erros de validação antes de responder, como o
  professor que corrige a prova inteira.

**Arquivos, por camada:**

| Camada | Arquivos principais |
|--------|---------------------|
| Domain | `Common/Entity.cs`, `Common/AggregateRoot.cs`, `Common/Result.cs`, `Validations/Error.cs`, `Validations/Notification.cs`, `Catalog/Product.cs`, `Catalog/ProductErrors.cs`, `Users/Profile.cs`, `Users/RegisterUserValidator.cs`, `Users/UserErrors.cs` |
| Application | `UseCases/IUseCase.cs`, `UseCases/Catalog/*`, `UseCases/Users/RegisterUserUseCase.cs`, `Repositories/*`, `Common/IUnitOfWork.cs`, `Services/IIdentityService.cs`, `Exceptions/DuplicateKeyException.cs`, `ApplicationDependencyInjection.cs` |
| Infrastructure | `Persistence/ApplicationDbContext.cs`, `Persistence/Configurations/*`, `Persistence/Repositories/*`, `Persistence/UnitOfWork.cs`, `Identity/*`, `InfrastructureDependencyInjection.cs`, migrations `InitialCreate` e `AddUserProfiles` |
| Api | `Program.cs`, `Controllers/ApiControllerBase.cs`, `Controllers/ProductsController.cs`, `Controllers/AuthController.cs`, `Logging/DraculaConsoleTheme.cs` |

---

## 1. Domain: as regras, sem dependências

### `Result` e `Error`

```csharp
// Ler o valor de uma falha é bug de quem chamou: falha alto em vez de devolver null.
public TValue Value =>
    IsSuccess ? _value! : throw new InvalidOperationException("Um resultado de falha não possui valor.");
```

- Um `Result` nunca é "meio sucesso, meio falha": o construtor recusa sucesso com erros e falha sem
  erros.
- Cada `Error` tem mensagem, código (`PRODUCT_SKU_TAKEN`, validado em UPPER_SNAKE_CASE), campo
  (`sku`) e **tipo** (`Validation`, `NotFound`, `Conflict`, `Failure`). O domínio não sabe de HTTP: é
  a `Api` que transforma o tipo em status (seção 4).
- Os erros moram em **catálogos** (`ProductErrors`, `UserErrors`), escritos uma vez só (D7).

### Validação com `Notification`

```csharp
// Única porta de entrada para criar um produto: ou volta um produto válido, ou a lista de erros.
public static Result<Product> Create(string sku, string name, decimal price, int stock, DateTimeOffset now)
{
    var notification = new Notification();
    new ProductValidator(sku, name, price, stock, notification).Validate();
    if (notification.HasErrors) return Result.Failure<Product>(notification.Errors);
    // O id nasce aqui, no C# (decisão D2).
    var product = new Product(Guid.CreateVersion7(), sku.Trim(), name.Trim(), price, stock, now);
    return Result.Success(product);
}
```

- **Construtor privado + `Create` estático**: não existe jeito de ter um `Product` inválido na mão.
- O validador **anota** cada erro e segue; por isso o `400` traz os 4 erros de uma vez.
- O `now` vem de fora (D4) e o `id` nasce no C# (D2).
- Os setters são `private set`: só o próprio produto muda o próprio estado.

### Usuário: o que é nosso e o que é do Identity

Login e senha são do ASP.NET Identity (na `Infrastructure`). `Profile` e `NotificationPreferences`
são **nossos**, no `Domain`, ligados pelo `UserId`. O `RegisterUserValidator` confere só o formato
(username, e-mail, senha preenchida). A política de senha fica com o Identity.

---

## 2. Application: o fluxo, só com interfaces

Todo caso de uso tem o mesmo formato:

```csharp
public interface IUseCase<in TRequest, TResponse>
{
    Task<TResponse> ExecuteAsync(TRequest request, CancellationToken cancellationToken = default);
}
```

### Produto: "perguntar antes" não basta

```csharp
// Esta pergunta só evita a exceção no caso comum. Quem garante de verdade é o índice único.
if (await products.ExistsBySkuAsync(product.Sku, cancellationToken))
    return Result.Failure<CreateProductOutput>(ProductErrors.SkuTaken);

products.Add(product);
try
{
    await unitOfWork.SaveChangesAsync(cancellationToken);
}
catch (DuplicateKeyException exception) when (exception.ConstraintName == "uq_products_sku")
{
    // Outro cadastro com o mesmo SKU salvou entre o ExistsBySkuAsync e o SaveChanges.
    return Result.Failure<CreateProductOutput>(ProductErrors.SkuTaken);
}
```

Dois cadastros ao mesmo tempo podem ouvir "não existe" e tentar salvar. Só o **banco** consegue
decidir quem chegou primeiro. A `DuplicateKeyException` é **nossa** (no `Application`), porque o caso
de uso não pode conhecer a `PostgresException`.

### Usuário: uma transação para tudo

```csharp
// 2. Uma transação só: o login, a role, o perfil e as preferências entram juntos, ou nada entra.
await using var transaction = await unitOfWork.BeginTransactionAsync(cancellationToken);

// 3. Login + senha + role Customer. O Identity já grava sozinho, dentro da transação acima.
var created = await identityService.CreateCustomerAsync(username, email, request.Password, now);
if (created.IsFailure)
    return Result.Failure<RegisterUserOutput>(created.Errors); // sem Commit = nada fica gravado

// 4. Perfil e preferências: os repositórios anotam, o Unit of Work grava.
profileRepository.Add(Profile.Create(userId, now));
notificationPreferencesRepository.Add(NotificationPreferences.CreateDefault(userId, now));
await unitOfWork.SaveChangesAsync(cancellationToken);
await transaction.CommitAsync(cancellationToken);
```

O Identity faz o próprio `SaveChanges` lá dentro. Sem a transação explícita, o login ficaria salvo
mesmo se o perfil falhasse. Com ela, quem sai sem `CommitAsync` (por `return` ou exceção) desfaz
tudo: o `await using` chama o `DisposeAsync`, que faz o rollback.

> No código de hoje esse trecho também publica o evento (passos 02 e 03).

---

## 3. Infrastructure: os "fornecedores"

### Banco seguindo o `schema.sql`

- `UseSnakeCaseNamingConvention()` (D1) e uma `IEntityTypeConfiguration` por entidade
  (`ProductConfiguration`, `ProfileConfiguration`), com tamanhos, `CHECK`s e índices do `schema.sql`.
- O `ApplicationDbContext` herda de `IdentityDbContext` e move as tabelas do Identity para o schema
  `users`.
- **O Identity cria o índice de e-mail sem `UNIQUE`.** O projeto torna ele único, para o banco garantir
  "um e-mail, uma conta":

```csharp
builder.Entity<ApplicationUser>().HasIndex(u => u.NormalizedEmail).HasDatabaseName("EmailIndex").IsUnique();
```

- A role `Customer` nasce pela migration (`HasData`), com `Id` e `ConcurrencyStamp` fixos (se mudassem a
  cada build, o EF pediria migration nova toda vez).
- Migrations: `InitialCreate` (schemas `users` e `catalog`, tabelas do Identity, `products`) e
  `AddUserProfiles` (`profiles` e `notification_preferences`, com FK e índice único em `user_id`).

### Traduzir erros de biblioteca

O `UnitOfWork` transforma o erro do Postgres no erro do `Application`:

```csharp
catch (DbUpdateException exception) when (exception.InnerException is PostgresException
                                          { SqlState: PostgresErrorCodes.UniqueViolation } postgres) // 23505
{
    throw new DuplicateKeyException(postgres.ConstraintName ?? "", exception);
}
```

O `IdentityService` faz o mesmo para o cadastro, e só para as **duas** constraints conhecidas:

```csharp
catch (DbUpdateException exception) when (exception.IsUniqueViolation("EmailIndex"))
{
    return Result.Failure<Guid>(UserErrors.EmailTaken);
}
catch (DbUpdateException exception) when (exception.IsUniqueViolation("UserNameIndex"))
{
    return Result.Failure<Guid>(UserErrors.UsernameTaken);
}
```

Qualquer outra `DbUpdateException` continua sendo `500`, como a TASK-001 pede ("não tratar toda
`DbUpdateException` como duplicidade"). Os erros de senha do Identity (`PasswordTooShort`,
`PasswordRequiresDigit`...) viram erros do catálogo `UserErrors`.

### Injeção de dependência

`AddInfrastructure` registra `DbContext`, Identity (`AddIdentityCore`, sem cookie nem login) e cada
interface com sua implementação, como `Scoped` (uma por requisição, todas com o mesmo `DbContext`).
`AddApplication` registra os casos de uso.

---

## 4. Api: o "garçom"

### De `Error` para status HTTP

```csharp
var status = first.Type switch
{
    ErrorType.Validation => StatusCodes.Status400BadRequest,
    ErrorType.NotFound => StatusCodes.Status404NotFound,
    ErrorType.Conflict => StatusCodes.Status409Conflict,
    _ => StatusCodes.Status500InternalServerError
};
```

O `ApiControllerBase` monta o Problem Details (D6): validação vai com a lista `errors` (cada um com
`code`, `detail` e `pointer`), os outros tipos vão com `detail` e `code`.

### Controllers finos

Cada Controller só converte `Request` → `Input`, chama o caso de uso e converte `Output` → `Response`
(ou `Error` → Problem Details). A entidade nunca sai direto no JSON: existe o `ProductResponse`.

### Ajustes no `Program.cs`

- `SuppressImplicitRequiredAttributeForNonNullableReferenceTypes = true`: sem isso, o ASP.NET
  responderia `400` sozinho, em inglês, antes do nosso domínio validar.
- `InvalidModelStateResponseFactory`: JSON quebrado vira `400` com `INVALID_REQUEST_BODY`.
- `AddProblemDetails` + `UseExceptionHandler` + `UseStatusCodePages`: exceção vira `500` sem stack
  trace, e rota inexistente vira `404` no mesmo formato.
- `AddSingleton(TimeProvider.System)`: o relógio (D4).
- Serilog no console, com o tema `DraculaConsoleTheme`.

---

## Como testar

Use o `src/Api/Api.http` (tem todas as chamadas abaixo) ou o `curl`, com a API rodando
(`./scripts/start-api.sh`).

**Produtos**

```bash
curl -i -X POST http://localhost:5247/api/v1/products -H "Content-Type: application/json" -d '{"sku":"CAM-001","name":"Camiseta Preta","price":79.90,"stock":10}'
```

`201` + `Location`. Repetir → `409`. Com `{"sku":"","name":"","price":-1,"stock":-5}` → `400` com 4
erros. `GET` com o id do `Location` → `200`; com um id qualquer → `404`.

**Cadastro**

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"maria.silva","email":"maria@example.com","password":"Senha123"}'
```

`201` com `userId` e `email`. Repetir → `409`. Com `{"username":"a","email":"nao-e-email","password":""}`
→ `400` com 3 erros.

**Rollback (desafio).** Renomeie a tabela de perfis, cadastre alguém novo (→ `500`) e confira que o
usuário **não** foi salvo. Depois desfaça:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c 'alter table users.profiles rename to profiles_off'
```

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c 'alter table users.profiles_off rename to profiles'
```

**Corrida.** 20 cadastros do mesmo e-mail ao mesmo tempo → 1 × `201` e 19 × `409`:

```bash
for i in $(seq 1 20); do curl -s -o /dev/null -w '%{http_code}\n' -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d "{\"username\":\"corrida$i\",\"email\":\"corrida@example.com\",\"password\":\"Senha123\"}" & done; wait
```

---

## Para pensar

**1. Avisar o resto do sistema (→ RabbitMQ).** O cadastro termina e ninguém fica sabendo. O módulo
Cart precisa abrir um carrinho para cada usuário novo. É o próximo passo.

**2. Código preparado para o futuro.** `AggregateRoot` com eventos de domínio, `Error.Failure` e
`Notification.ToResult` existem, mas ainda não são usados. Vale decidir: usar quando chegar a hora, ou
remover até lá (o `CLAUDE.md` pede "nada de abstração para o futuro").

**3. SKU diferencia maiúsculas.** `cam-001` e `CAM-001` viram dois produtos. É o comportamento
desejado?

---

## Checklist

- [x] Domain: `Entity`, `Result`, `Error`, `Notification`, `Product`, `Profile` e os catálogos de erro.
- [x] Application: `IUseCase`, repositórios, `IUnitOfWork`, `IIdentityService` e os três casos de uso.
- [x] Infrastructure: `ApplicationDbContext`, configurações, repositórios, `UnitOfWork`, `IdentityService`.
- [x] Migrations `InitialCreate` e `AddUserProfiles`.
- [x] Api: `Program.cs`, `ApiControllerBase`, `ProductsController`, `AuthController`.
- [x] Testes de "Como testar".
