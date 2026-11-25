# Próximo passo

Aqui fica o código que você pediu, com a explicação de cada parte.
Leia com calma, digite o código você mesmo (não copie e cole!) e teste.

---

## Mapa da jornada

Cada item abaixo vai virar um ou mais passos. Uma explicação rápida de cada um:

| #   | Conceito            | Em uma frase                                                                                            |
| --- | ------------------- | ------------------------------------------------------------------------------------------------------- |
| 0   | Base do projeto     | Uma API simples com Produtos e Pedidos salvos no banco.                                                 |
| 1   | **RabbitMQ**        | Um "correio" entre partes do sistema: alguém deixa uma mensagem e outro lê depois, sem ficar esperando. |
| 2   | **Outbox**          | Salvar a mensagem no banco _junto_ com o pedido, para nunca perder uma mensagem se o RabbitMQ cair.     |
| 3   | **Inbox**           | Anotar quais mensagens já foram processadas, para não processar a mesma mensagem duas vezes.            |
| 4   | **Concorrência**    | O que acontece quando duas pessoas compram o último item do estoque ao mesmo tempo.                     |
| 5   | **Paralelismo**     | Fazer várias tarefas ao mesmo tempo para terminar mais rápido.                                          |
| 6   | **Circuit Breaker** | Um "disjuntor": se um serviço externo está falhando, paramos de chamá-lo por um tempo.                  |
| 7   | **Redis**           | Uma memória muito rápida para guardar dados que são lidos o tempo todo (cache).                         |
| 8   | **Rate Limit**      | Limitar quantas requisições alguém pode fazer por minuto.                                               |

---

## Decisões do projeto (consulta)

Valem para todas as entidades e migrations. Volte aqui quando tiver dúvida.

#### D1. Nomes em `snake_case` (ex.: `created_at`, `reserved_stock`)

O Postgres transforma em minúsculo todo nome que **não** está entre aspas. Com
PascalCase (`Products`) você teria que escrever `SELECT * FROM "Products"` para sempre.
Com `snake_case`, escreve só `SELECT * FROM products`.

O EF Core, por padrão, usa o nome da classe C#. Para converter automaticamente, vamos usar
o pacote **`EFCore.NamingConventions`**. Sem ele, você teria que escrever
`.HasColumnName("created_at")` em cada propriedade de cada entidade.

> **Exceção: tabelas do Identity.** Elas mantêm o nome do `schema.sql` (`users."AspNetUsers"`),
> definido no `ApplicationDbContext`, mas as colunas também saem em `snake_case` (`user_name`).
> No `psql`, use aspas só no nome da tabela: `select * from users."AspNetUsers"`.

#### D2. O `id` é gerado no C#, com `Guid.CreateVersion7()`

A sua classe `Entity` recebe o `id` pelo construtor. Quem cria a entidade gera o `id`:

```csharp
var product = new Product(Guid.CreateVersion7(), name, price, now); // id nasce no C#, antes de salvar
```

- **Por que no C#?** Você já sabe o `id` antes de ir ao banco. Isso é útil no Outbox, quando
  a mensagem precisar do `id` do pedido.
- **Por que versão 7?** O UUID v7 começa com a data/hora, então os ids novos ficam sempre
  "no fim da fila". É como guardar livros novos no fim da estante em vez de abrir espaço no
  meio: o índice do banco fica arrumado e rápido.

#### D3. Status = `enum` do C# salvo como texto + `CHECK`

O EF Core **não sabe criar `DOMAIN`**. A mesma proteção sai com um `CHECK` na tabela.

Um cuidado: `.HasConversion<string>()` salva o nome do enum **do jeito que está escrito no C#**
(`OutOfStock`), mas o `schema.sql` usa `OUT_OF_STOCK`. Por isso o conversor vai escrito à mão:

```csharp
builder.Property(p => p.Status)
    .HasConversion(
        status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()), // OutOfStock -> "OUT_OF_STOCK"
        text => Enum.Parse<ProductStatus>(text.Replace("_", ""), true))           // "OUT_OF_STOCK" -> OutOfStock
    .HasMaxLength(20);

builder.ToTable(t => t.HasCheckConstraint(
    "chk_products_status",
    "status IN ('DRAFT', 'ACTIVE', 'INACTIVE', 'OUT_OF_STOCK', 'DISCONTINUED')"));
```

`JsonNamingPolicy` vem do `System.Text.Json`, que já faz parte do .NET (nenhum pacote extra).

#### D4. A hora vem de fora: o domínio recebe `now` como parâmetro

O domínio **nunca** lê `DateTime.UtcNow` sozinho. Quem chama (a `application`) pega a hora
no `TimeProvider` do .NET e passa para a entidade:

```csharp
public void ChangePrice(decimal newPrice, DateTimeOffset now)
{
    Price = newPrice;
    UpdatedAt = now; // o domínio não sabe de onde veio a hora, só usa
}
```

**Por quê?** Nos testes você passa a data que quiser (`new DateTimeOffset(2026, 1, 1, ...)`)
e testa expiração, prazo e validade sem esperar o relógio andar.

- O relógio de verdade é registrado no `Program.cs`: `builder.Services.AddSingleton(TimeProvider.System)`.
- Nos testes de integração entra o `FakeTimeProvider` (pacote
  `Microsoft.Extensions.TimeProvider.Testing`), um relógio que você adianta na mão.

#### D5. O que o EF Core não cria sozinho

Views, functions e triggers não têm comando no EF. Quando precisarmos de uma, ela vai num
`migrationBuilder.Sql("...")` dentro da migration. Nenhuma das primeiras migrations precisa disso.

#### D6. Respostas de erro no padrão RFC 9457 (Problem Details)

A **RFC 9457** é o padrão da internet para "como uma API HTTP descreve um erro". Ela substitui a
antiga RFC 7807. Em vez de cada API inventar seu formato (`{"erro": "..."}`, `{"message": "..."}`),
todo erro sai com o mesmo "envelope", com `Content-Type: application/problem+json`:

| Campo      | O que é                                               | Exemplo                                               |
| ---------- | ----------------------------------------------------- | ----------------------------------------------------- |
| `type`     | Link que identifica o **tipo** de problema            | `https://tools.ietf.org/html/rfc9110#section-15.5.10` |
| `title`    | Resumo curto do tipo, igual para todas as ocorrências | `Conflict`                                            |
| `status`   | O status HTTP, repetido no corpo                      | `409`                                                 |
| `detail`   | Explicação **desta** ocorrência, para humanos         | `Já existe um produto com este SKU.`                  |
| `instance` | Onde aconteceu                                        | `/api/v1/products`                                    |

A RFC permite **campos extras** ("extensões"). Usamos três:

- `code`: o código estável do nosso `Error` (`PRODUCT_SKU_TAKEN`). O front-end decide pelo
  `code`, nunca pelo texto do `detail`, que pode mudar ou ser traduzido.
- `errors`: em erro de validação, a lista com **todos** os problemas, cada um com `code`,
  `detail` e `pointer` (o campo do corpo, em JSON Pointer: `#/price`). É o formato do exemplo da
  seção 3 da própria RFC.
- `traceId`: o ASP.NET acrescenta sozinho. Serve para achar a requisição no log.

É como o formulário padrão de reclamação de uma companhia aérea: qualquer funcionário sabe onde
fica cada informação, sem precisar ler um texto livre. Tudo isso é nativo do ASP.NET Core
(`AddProblemDetails`), sem pacote extra.

#### D7. Erros num catálogo por entidade (`UserErrors`, `ProductErrors`)

Todo erro (mensagem + código + campo) é escrito **uma vez só**, num catálogo da entidade, no
`Domain`. Validadores, casos de uso e a `Infrastructure` usam o erro pronto
(`AddError(UserErrors.EmailRequired)`), nunca o texto solto.

- **Código no padrão `<ENTIDADE>_<CAMPO>_<PROBLEMA>`**: `USER_EMAIL_TAKEN`, `PRODUCT_SKU_TOO_LONG`.
  Quando não há campo: `PRODUCT_NOT_FOUND`.
- **Mensagem que depende de um valor** vira método: `UserErrors.PasswordTooShort(8)`.
- **Erro de biblioteca** (Identity, Postgres) é traduzido para o catálogo na `Infrastructure`. A
  biblioteca só diz **qual** regra falhou; o texto e o código são sempre os nossos.

#### Colinha: do `schema.sql` para o EF Core

| No `schema.sql`                             | No EF Core                                                                       |
| ------------------------------------------- | -------------------------------------------------------------------------------- |
| nomes `snake_case`                          | `options.UseNpgsql(...).UseSnakeCaseNamingConvention()`                          |
| `catalog.products` (schema + tabela)        | `builder.ToTable("products", "catalog")`                                         |
| `CHECK (price >= 0)`                        | `builder.ToTable(t => t.HasCheckConstraint("chk_products_price", "price >= 0"))` |
| `DOMAIN` de status                          | `enum` + `.HasConversion<string>()` + `HasCheckConstraint` (D3)                  |
| `UNIQUE INDEX ... WHERE deleted_at IS NULL` | `builder.HasIndex(p => p.Sku).IsUnique().HasFilter("deleted_at IS NULL")`        |
| `GENERATED ALWAYS AS (...) STORED`          | `.HasComputedColumnSql("stock - reserved_stock", stored: true)`                  |
| `version` (concorrência otimista)           | `.IsConcurrencyToken()`                                                          |
| `CREATE EXTENSION citext`                   | `modelBuilder.HasPostgresExtension("citext")`                                    |
| view / function / trigger                   | `migrationBuilder.Sql("...")` dentro da migration                                |
| (não existe no banco) eventos de domínio    | `builder.Ignore(o => o.DomainEvents)` em todo `AggregateRoot`                    |

> O texto dentro de `HasFilter` e `HasCheckConstraint` é SQL puro: use o nome da **coluna**
> (`deleted_at`), não o da propriedade C# (`DeletedAt`).

---

## Passo atual — Inbox: processar cada mensagem uma vez só (TASK-001, fatia 4)

**Onde vamos chegar:** o consumer do Cart passa a anotar numa tabela (`shared.inbox_messages`)
cada mensagem que processa. Se a **mesma** mensagem chegar de novo, ele percebe, ignora e segue.
É o item **3 – Inbox** do mapa, e o "consumer idempotente por `EventId`" que a TASK-001 pede.

**O problema que ele resolve** (o primeiro "Para pensar" do Outbox): o `OutboxProcessor` envia a
mensagem e **só depois** marca `PUBLISHED`. Se a API cair entre as duas coisas, a mensagem sai de
novo quando ela voltar. Não é teoria: no meu teste, forcei essa situação (seção "Como testar", item
0) e o consumer processou o **mesmo** evento duas vezes:

```
[21:58:59 INF] Carrinho seria aberto para o usuário 01a21036-8387-... (evento 01a21036-845f-...)
[21:59:01 INF] Carrinho seria aberto para o usuário 01a21036-8387-... (evento 01a21036-845f-...)
```

Hoje é só uma linha a mais no log. Quando o Cart existir de verdade, seriam **dois carrinhos**
para o mesmo usuário. E o RabbitMQ também pode entregar repetido por conta própria (por exemplo,
se a conexão cair antes do `ack` chegar). Mensageria é sempre "pelo menos uma vez": quem recebe
precisa saber lidar com repetidas.

**A ideia do Inbox** é o espelho do Outbox: o Outbox anota o que **sai**, o Inbox anota o que
**entra**. Antes de processar, o consumer anota o `EventId`. A chave da tabela não deixa anotar o
mesmo `EventId` duas vezes. Então, se a anotação não entrou, a mensagem é repetida.

É o porteiro de uma festa com a lista de convidados: cada convite tem um número. Na primeira vez,
ele risca o número e deixa entrar. Se alguém aparecer de novo com o mesmo convite, o número já está
riscado, e a pessoa não entra duas vezes.

```
fila "cart.user-registered" ──▶ UserRegisteredConsumer ──▶ HandleUserRegisteredUseCase
                                                              │  (uma transação)
                                                              ├─ 1. anota o EventId no Inbox
                                                              │     já estava lá? → "repetida", não faz nada
                                                              └─ 2. faz o efeito (abrir o carrinho)
```

**Termos novos:**

- **Idempotente**: dá o mesmo resultado não importa quantas vezes você faça. Apertar o botão do
  elevador cinco vezes não chama cinco elevadores.
- **Chave composta**: uma chave primária feita de **duas** colunas. Aqui, `(consumer_module,
  message_id)`: o Cart só pode anotar uma vez cada mensagem, mas o módulo de e-mail, no futuro,
  pode anotar a mesma mensagem para ele.
- **`ON CONFLICT DO NOTHING`**: um recurso do Postgres para "insere, a não ser que já exista; nesse
  caso, não faça nada (e não dê erro)".

Testei todo o código abaixo numa cópia do projeto, com um banco temporário e um *virtual host*
separado no RabbitMQ (já apagados). Compila sem avisos e os resultados são exatamente os de "Como
testar".

**Arquivos deste passo:**

| Arquivo | Camada | O que é |
|---------|--------|---------|
| `src/Application/Services/IInboxService.cs` | Application | 🆕 "Já processei esta mensagem?" |
| `src/Application/UseCases/Cart/HandleUserRegisteredUseCase.cs` | Application | 🆕 O que o Cart faz quando alguém se cadastra |
| `src/Application/ApplicationDependencyInjection.cs` | Application | ✏️ Registra o caso de uso novo |
| `src/Infrastructure/Inbox/InboxMessage.cs` | Infrastructure | 🆕 Uma linha da tabela + o enum `InboxStatus` |
| `src/Infrastructure/Persistence/Configurations/InboxMessageConfiguration.cs` | Infrastructure | 🆕 Mapeamento de `shared.inbox_messages` |
| `src/Infrastructure/Persistence/ApplicationDbContext.cs` | Infrastructure | ✏️ `DbSet<InboxMessage>` |
| `src/Infrastructure/Inbox/InboxService.cs` | Infrastructure | 🆕 O `IInboxService` com `ON CONFLICT` |
| `src/Infrastructure/InfrastructureDependencyInjection.cs` | Infrastructure | ✏️ "IInboxService → InboxService" |
| `src/Api/Consumers/UserRegisteredConsumer.cs` | Api | ✏️ Chama o caso de uso em vez de só logar |
| `src/Infrastructure/Migrations/..._AddInbox.cs` | Infrastructure | 🆕 Gerada pelo `new-migration.sh` |

---

### 1. A pergunta "já processei?" (Application)

**Onde:** `src/Application/Services/IInboxService.cs`.

```csharp
namespace Application.Services;

// A "lista de convidados" de quem consome mensagens: anota quais mensagens cada módulo já processou.
// Quem implementa é a Infrastructure (InboxService), com uma tabela no Postgres.
public interface IInboxService
{
    // Anota que o módulo (ex.: "cart") recebeu a mensagem. Devolve true na PRIMEIRA vez e false se a
    // mensagem já estava anotada (é repetida). Roda dentro da transação do IUnitOfWork: se a transação
    // for desfeita, a anotação também é.
    Task<bool> TryRegisterAsync(string consumer, Guid messageId, string eventType, CancellationToken cancellationToken = default);
}
```

O Application só sabe que existe uma "lista de mensagens já processadas". Que é uma tabela do
Postgres, ele não sabe. Mesma ideia do `IEventPublisher`.

---

### 2. O caso de uso do Cart (Application)

**Onde:** `src/Application/UseCases/Cart/HandleUserRegisteredUseCase.cs` (pasta nova `Cart`).

```csharp
using Application.Common;
using Application.Events;
using Application.Services;
using Domain.Common;

namespace Application.UseCases.Cart;

public sealed record HandleUserRegisteredInput(Guid EventId, Guid UserId);

// AlreadyProcessed = true quando a mensagem é repetida e foi ignorada.
public sealed record HandleUserRegisteredOutput(bool AlreadyProcessed);

// O que o módulo Cart faz quando um usuário se cadastra. Hoje só anota no Inbox; quando o Cart
// existir, é aqui que o carrinho vai ser aberto, na mesma transação da anotação.
public sealed class HandleUserRegisteredUseCase(IInboxService inbox, IUnitOfWork unitOfWork)
    : IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>
{
    private const string Consumer = "cart"; // o nome do módulo que está consumindo

    public async Task<Result<HandleUserRegisteredOutput>> ExecuteAsync(HandleUserRegisteredInput request, CancellationToken cancellationToken = default)
    {
        // 1. Uma transação só: a anotação no Inbox e o efeito (abrir o carrinho) entram juntos, ou nada entra.
        await using var transaction = await unitOfWork.BeginTransactionAsync(cancellationToken);

        // 2. "Já vi esta mensagem?" Se sim, é repetida: não faz nada (e quem chamou dá o ack mesmo assim).
        var firstTime = await inbox.TryRegisterAsync(Consumer, request.EventId, UserRegisteredIntegrationEventV1.RoutingKey, cancellationToken);
        if (!firstTime)
            return Result.Success(new HandleUserRegisteredOutput(AlreadyProcessed: true));

        // 3. O efeito de verdade entra aqui. Quando o módulo Cart existir:
        //    carts.Add(Cart.Open(request.UserId, now));

        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken); // anotação + efeito confirmados juntos

        return Result.Success(new HandleUserRegisteredOutput(AlreadyProcessed: false));
    }
}
```

- **Por que um caso de uso, se hoje ele quase não faz nada?** Porque o consumer é uma porta de
  entrada, como um Controller: ele recebe a mensagem e chama o `Application`. A regra de negócio
  ("cada cadastro abre um carrinho, uma vez só") fica no caso de uso. Quando o Cart existir, você
  mexe só aqui.
- **A transação é o ponto principal do Inbox.** A anotação e o efeito precisam entrar **juntos**:
  - se a anotação entrasse e o efeito falhasse, a mensagem ficaria marcada como processada sem ter
    sido. Ela nunca seria tentada de novo: o carrinho **nunca** abriria;
  - se o efeito entrasse e a anotação não, a próxima entrega repetida faria o efeito **de novo**.
  Com os dois na mesma transação, ou os dois ficam, ou nenhum fica.
- **Repetida devolve `Success`**, não erro. Para o Cart, receber de novo uma mensagem já processada
  é normal: o trabalho já foi feito.

**Onde:** `src/Application/ApplicationDependencyInjection.cs`. O `using` no topo e a linha junto
das outras:

```csharp
using Application.UseCases.Cart;
```

```csharp
        services.AddScoped<IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>, HandleUserRegisteredUseCase>();
```

---

### 3. A tabela (Infrastructure)

**Onde:** `src/Infrastructure/Inbox/InboxMessage.cs` (pasta nova `Inbox`).

```csharp
namespace Infrastructure.Inbox;

// Uma linha da tabela shared.inbox_messages: "o módulo X já processou a mensagem Y".
// Como o OutboxMessage, é um detalhe de entrega de mensagens, então mora na Infrastructure.
public sealed class InboxMessage
{
    public string ConsumerModule { get; private set; } = null!; // quem consumiu, ex.: "cart"
    public string MessageId { get; private set; } = null!;      // o EventId da mensagem
    public string EventType { get; private set; } = null!;      // ex.: "users.user-registered"
    public DateTimeOffset ReceivedOn { get; private set; }
    public DateTimeOffset? ProcessedOn { get; private set; }
    public InboxStatus Status { get; private set; }

    private InboxMessage() { } // usado só pelo EF Core (as linhas são inseridas pelo InboxService, em SQL)
}

// Os mesmos valores do DOMAIN shared.inbox_status do schema.sql.
// Neste passo só usamos Processed: a anotação e o efeito são gravados juntos, na mesma transação.
public enum InboxStatus
{
    Processing,
    Processed,
    Failed
}
```

**Onde:** `src/Infrastructure/Persistence/Configurations/InboxMessageConfiguration.cs`.

```csharp
using System.Text.Json;
using Infrastructure.Inbox;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Infrastructure.Persistence.Configurations;

// Tabela shared.inbox_messages (igual ao db/schema.sql, só com as colunas que este passo usa).
public sealed class InboxMessageConfiguration : IEntityTypeConfiguration<InboxMessage>
{
    public void Configure(EntityTypeBuilder<InboxMessage> builder)
    {
        builder.ToTable("inbox_messages", "shared", t =>
            t.HasCheckConstraint("ck_inbox_messages_status", "status IN ('PROCESSING', 'PROCESSED', 'FAILED')"));

        // A chave é o PAR (módulo, mensagem): o banco nunca deixa o mesmo módulo anotar a mesma
        // mensagem duas vezes. Outro módulo (ex.: "email") pode anotar a mesma mensagem, para ele.
        builder.HasKey(m => new { m.ConsumerModule, m.MessageId }).HasName("pk_inbox_messages");

        builder.Property(m => m.ConsumerModule).HasMaxLength(50);
        builder.Property(m => m.MessageId).HasMaxLength(128);
        builder.Property(m => m.EventType).HasMaxLength(256);

        // Enum salvo como texto em UPPER_SNAKE (decisão D3): Processed -> "PROCESSED".
        builder.Property(m => m.Status)
            .HasConversion(
                status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()),
                text => Enum.Parse<InboxStatus>(text.Replace("_", ""), true))
            .HasMaxLength(20);
    }
}
```

- **A chave composta é quem faz o trabalho.** É ela que garante, no banco, que o mesmo módulo nunca
  anota a mesma mensagem duas vezes, mesmo com duas entregas no mesmo milissegundo.
- **`message_id` é texto (`VARCHAR(128)`)**, como no `schema.sql`. Hoje guardamos um `Guid`, mas
  assim a tabela aceita o id de qualquer sistema que um dia mandar mensagens para nós.
- **Só as colunas que este passo usa.** O `schema.sql` também tem `lease_expires_on` (para
  processamentos longos) e um índice para limpar linhas antigas. Chegam quando forem precisos.

**Onde:** `src/Infrastructure/Persistence/ApplicationDbContext.cs`. O `using` no topo e o `DbSet`
junto dos outros:

```csharp
using Infrastructure.Inbox;
```

```csharp
    public DbSet<InboxMessage> InboxMessages => Set<InboxMessage>();
```

---

### 4. A anotação, com `ON CONFLICT` (Infrastructure)

**Onde:** `src/Infrastructure/Inbox/InboxService.cs`.

```csharp
using Application.Services;
using Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Infrastructure.Inbox;

// A implementação do IInboxService com Postgres.
public sealed class InboxService(ApplicationDbContext db, TimeProvider clock) : IInboxService
{
    public async Task<bool> TryRegisterAsync(string consumer, Guid messageId, string eventType, CancellationToken cancellationToken = default)
    {
        var now = clock.GetUtcNow();

        // "Anota, a não ser que já esteja anotada": o ON CONFLICT DO NOTHING faz o Postgres ignorar a
        // linha repetida em vez de dar erro. O banco devolve quantas linhas inseriu: 1 = primeira vez,
        // 0 = já existia. Mesmo com duas entregas ao mesmo tempo, só uma consegue inserir.
        // Os {valores} viram parâmetros do SQL (nada de texto colado), então não há risco de SQL injection.
        var inserted = await db.Database.ExecuteSqlAsync($"""
            INSERT INTO shared.inbox_messages (consumer_module, message_id, event_type, received_on, processed_on, status)
            VALUES ({consumer}, {messageId.ToString()}, {eventType}, {now}, {now}, 'PROCESSED')
            ON CONFLICT (consumer_module, message_id) DO NOTHING
            """, cancellationToken);

        return inserted == 1;
    }
}
```

- **Por que SQL, e não `db.InboxMessages.Add(...)`?** Com o `Add`, a linha só iria para o banco no
  `SaveChanges`, lá no fim, **depois** do efeito. E a repetida viraria uma exceção de chave
  duplicada, que ainda estragaria a transação. Com o `ON CONFLICT DO NOTHING`, a pergunta e a
  anotação acontecem numa coisa só, logo no começo, e o banco responde com um número: 1 (anotou) ou
  0 (já existia). Sem exceção.
- **"Perguntar antes e anotar depois" não serviria.** Um `if (já existe?) ... else anota` deixa uma
  janela entre a pergunta e a anotação: duas entregas ao mesmo tempo ouviriam "não existe" e as
  duas processariam. É o mesmo problema do SKU repetido. Aqui o próprio banco decide quem chegou
  primeiro.
- **`ExecuteSqlAsync($"...")`** parece texto colado, mas não é: o EF transforma cada `{valor}` num
  parâmetro do SQL. Por isso não há risco de *SQL injection* (alguém mandar um texto que vira
  comando no banco). Nunca monte SQL com `+` ou com `string.Format`.
- **Roda dentro da transação do caso de uso**, porque usa o mesmo `ApplicationDbContext`. Se a
  transação for desfeita, a anotação também é.

---

### 5. Ligar a implementação (Infrastructure)

**Onde:** `src/Infrastructure/InfrastructureDependencyInjection.cs`. O `using` no topo e o bloco
logo depois do bloco do Outbox:

```csharp
using Infrastructure.Inbox;
```

```csharp
        // --- Inbox ---------------------------------------------------------------
        // Scoped porque usa o ApplicationDbContext: precisa ser o mesmo do caso de uso, para a
        // anotação entrar na mesma transação.
        services.AddScoped<IInboxService, InboxService>();
```

---

### 6. O consumer chama o caso de uso (Api)

**Onde:** `src/Api/Consumers/UserRegisteredConsumer.cs` (substitui tudo).

```csharp
using System.Text.Json;
using Application.Events;
using Application.UseCases;
using Application.UseCases.Cart;
using Domain.Common;
using Infrastructure.Messaging;
using RabbitMQ.Client;
using RabbitMQ.Client.Events;

namespace Api.Consumers;

// Faz o papel do módulo Cart: escuta "usuário cadastrado" e chama o caso de uso do Cart.
// BackgroundService = uma tarefa que roda em segundo plano enquanto a API estiver de pé.
public sealed class UserRegisteredConsumer(
    IConnection connection,
    IServiceScopeFactory scopeFactory,
    ILogger<UserRegisteredConsumer> logger) : BackgroundService
{
    // A "caixa postal" do Cart. Cada módulo interessado no evento tem a sua fila.
    private const string QueueName = "cart.user-registered";

    private IChannel? _channel;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var channel = await connection.CreateChannelAsync(cancellationToken: stoppingToken);
        _channel = channel;

        // Monta o caminho: exchange -> (binding pela routing key) -> fila. Tudo idempotente.
        await channel.ExchangeDeclareAsync(RabbitMqPublisher.EventsExchange, ExchangeType.Topic, durable: true, cancellationToken: stoppingToken);
        await channel.QueueDeclareAsync(QueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: stoppingToken);
        await channel.QueueBindAsync(QueueName, RabbitMqPublisher.EventsExchange, UserRegisteredIntegrationEventV1.RoutingKey, cancellationToken: stoppingToken);

        // No máximo 10 mensagens "na mão" sem confirmar. O resto espera na fila.
        await channel.BasicQosAsync(prefetchSize: 0, prefetchCount: 10, global: false, cancellationToken: stoppingToken);

        var consumer = new AsyncEventingBasicConsumer(channel);
        consumer.ReceivedAsync += async (_, delivery) =>
        {
            try
            {
                var message = JsonSerializer.Deserialize<UserRegisteredIntegrationEventV1>(delivery.Body.Span, JsonSerializerOptions.Web)!;

                // O consumer vive a aplicação inteira, mas o caso de uso (e o DbContext dele) é "um por
                // requisição". Cada mensagem ganha um escopo novo, como se fosse uma requisição HTTP.
                using var scope = scopeFactory.CreateScope();
                var handleUserRegistered = scope.ServiceProvider
                    .GetRequiredService<IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>>();

                var result = await handleUserRegistered.ExecuteAsync(
                    new HandleUserRegisteredInput(message.EventId, message.UserId), stoppingToken);

                if (result.Value.AlreadyProcessed)
                    logger.LogInformation("Mensagem repetida ignorada: evento {EventId} já foi processado", message.EventId);
                else
                    logger.LogInformation("Carrinho seria aberto para o usuário {UserId} (evento {EventId})", message.UserId, message.EventId);

                // ack = "recebi e processei, pode apagar da fila". Repetida também leva ack:
                // ela já foi processada antes, então pode sair da fila.
                await channel.BasicAckAsync(delivery.DeliveryTag, multiple: false);
            }
            catch (Exception exception)
            {
                logger.LogError(exception, "Falha ao processar UserRegistered");
                // nack sem requeue = descarta. Devolver para a fila faria uma mensagem com defeito
                // voltar para sempre. Guardar as que falharam (dead letter) vem num passo futuro.
                await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: false);
            }
        };

        // autoAck: false = a mensagem só sai da fila quando a gente der o ack lá em cima.
        await channel.BasicConsumeAsync(QueueName, autoAck: false, consumer: consumer, cancellationToken: stoppingToken);
    }

    public override void Dispose()
    {
        _channel?.Dispose(); // fecha o canal quando a API desliga
        base.Dispose();
    }
}
```

O que mudou:

- **Recebe o `IServiceScopeFactory`** e abre um escopo por mensagem. É o mesmo motivo do
  `OutboxProcessor`: o consumer vive a aplicação inteira (`Singleton`), mas o caso de uso e o
  `DbContext` dele são "um por requisição" (`Scoped`).
- **Quem decide se é repetida é o caso de uso.** O consumer só escreve no log o que aconteceu.
- **Repetida também leva `ack`.** Ela já foi processada antes, então pode sair da fila. Se o
  consumer não desse o `ack`, a mensagem ficaria voltando para sempre.

---

### 7. A migration

```bash
./scripts/new-migration.sh AddInbox
```

Confira se o `Up` tem exatamente isto:

- `CreateTable("inbox_messages")` no schema `shared`, com as 6 colunas.
- `PrimaryKey("pk_inbox_messages", ...)` com **duas** colunas: `consumer_module` e `message_id`.
- `CheckConstraint("ck_inbox_messages_status", ...)`.

O schema `shared` já existe (o Outbox criou), por isso não aparece `EnsureSchema`. Depois, aplique:

```bash
./scripts/migration.sh
```

---

### Como testar

Deixe à mão a consulta que mostra o Inbox:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "select consumer_module, left(message_id, 13) as message_id, event_type, status, processed_on from shared.inbox_messages"
```

**0. (Opcional, antes de digitar o passo) Ver o problema.** Com o código do Outbox, cadastre alguém
e, uns segundos depois, simule a "janelinha" voltando a mensagem para `PENDING`:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "update shared.outbox_messages set status = 'PENDING', processed_on = null"
```

O worker envia de novo, e o log mostra **duas** linhas `Carrinho seria aberto` com o **mesmo**
evento.

**1. O caminho feliz.** Com o passo pronto, suba a API (`./scripts/start-api.sh`) e cadastre alguém
novo pelo Postman ou pelo `curl`:

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"carla.souza","email":"carla@example.com","password":"Senha123"}'
```

Uma linha `Carrinho seria aberto` no log, e uma linha no Inbox:

```
 consumer_module |  message_id   |      event_type       |  status
-----------------+---------------+-----------------------+-----------
 cart            | 01a21038-13f1 | users.user-registered | PROCESSED
```

**2. A janelinha de novo, agora com o Inbox.** Rode o mesmo `update` do item 0. O worker envia de
novo, e desta vez o log mostra:

```
[22:01:05 INF] Outbox: evento users.user-registered 01a21038-13f1-... enviado
[22:01:05 INF] Mensagem repetida ignorada: evento 01a21038-13f1-... já foi processado
```

O Inbox continua com **uma** linha para esse evento.

**3. Mandar repetida pelo painel do RabbitMQ.** Aqui você mesmo faz o papel do RabbitMQ entregando
repetido. Primeiro, copie o JSON de um evento:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -tA -c "select payload from shared.outbox_messages limit 1"
```

Abra http://localhost:15672 (usuário e senha `guest`), aba **Exchanges** → `ecommerce.events` →
**Publish message**:

- *Routing key*: `users.user-registered`
- *Properties*: `content_type` = `application/json`
- *Payload*: o JSON que você copiou

Clique em **Publish message** quantas vezes quiser. No meu teste, mandei 3 vezes: 3 linhas
`Mensagem repetida ignorada`, nenhum carrinho a mais. Somando tudo, o mesmo evento chegou **5
vezes**, e o carrinho foi "aberto" **uma**.

**4. Nada mais mudou.** Cadastro novo continua dando `201` com uma linha de carrinho, e a corrida
de 20 cadastros do mesmo e-mail continua 1 × 201 e 19 × 409. No fim do meu teste: 3 usuários, 3
eventos no Outbox, 3 linhas no Inbox, 3 carrinhos no log.

---

### Para pensar

**1. Mensagem com defeito.** Se o caso de uso falhar (o banco caiu, um bug), a transação é desfeita
(a anotação some junto) e o consumer dá `nack` sem devolver para a fila: a mensagem é descartada.
Devolver para a fila seria seguro com o Inbox (ela não seria processada duas vezes), mas uma
mensagem que **sempre** falha voltaria para sempre. O certo é guardá-la numa fila separada, a
*dead letter queue*, para alguém olhar depois. Fica para um passo futuro.

**2. A tabela cresce para sempre.** Cada mensagem processada vira uma linha. Repetidas costumam
chegar em minutos, não em meses, então dá para apagar as linhas antigas (por exemplo, com mais de
30 dias). É para isso que o `schema.sql` tem o índice `ix_inbox_messages_consumer_received_on`.

**3. Dois workers do Outbox (→ Concorrência).** O Inbox protege o consumer de mensagens repetidas,
mas não impede que duas instâncias do `OutboxProcessor` enviem tudo em dobro. É o próximo item do
mapa: **Concorrência**.

---

## Histórico

_(resumo de uma linha de cada passo concluído)_

- Base do projeto: produtos (`/api/v1/products`) e cadastro de usuário (`/api/v1/auth/register`, TASK-001 fatia 1) com Identity, Problem Details (RFC 9457), Serilog no console e cadastros simultâneos respondendo 409.
- Clean Architecture: casos de uso com `IUseCase` (Input/Output + `Result`), repositórios, `IUnitOfWork` e `IIdentityService` no `Application`; implementações na `Infrastructure`; erros nos catálogos `UserErrors` e `ProductErrors` (D7).
- RabbitMQ (TASK-001 fatia 2): `UserRegisteredIntegrationEventV1` publicado por `IEventPublisher` → `RabbitMqPublisher`, exchange `ecommerce.events`, fila `cart.user-registered` e o `UserRegisteredConsumer`.
- Outbox (TASK-001 fatia 3): o evento vai para `shared.outbox_messages` na mesma transação do usuário (`OutboxEventPublisher`) e o `OutboxProcessor` envia ao RabbitMQ a cada 2 s; script `new-migration.sh` para criar migrations.
