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

## Passo atual — Outbox: nunca mais perder um evento (TASK-001, fatia 3)

**Onde vamos chegar:** o evento `UserRegisteredIntegrationEventV1` passa a ser gravado numa tabela
(`shared.outbox_messages`) **na mesma transação** do usuário. Um *worker* em segundo plano lê essa
tabela a cada 2 segundos e envia o que estiver pendente para o RabbitMQ. É o item **2 – Outbox** do
mapa.

**O problema que ele resolve** (você viu no passo do RabbitMQ): o cadastro gravava em **dois
lugares**, o Postgres e o RabbitMQ, sem uma transação que cobrisse os dois. Com o RabbitMQ fora do
ar, a Ana era salva, recebia 500, e o aviso dela se perdia para sempre.

**A ideia do Outbox:** se o problema é gravar em dois lugares, grava num só. O evento vira uma
linha no **mesmo banco**, no **mesmo** `SaveChanges` do perfil. Ou o usuário e o evento ficam
juntos, ou nenhum dos dois fica. Enviar para o RabbitMQ vira um trabalho separado, que pode falhar
e tentar de novo quantas vezes precisar.

É a **caixa de saída** do seu e-mail: quando você clica em "enviar" sem internet, o e-mail não
some. Ele fica na caixa de saída, e o programa envia sozinho quando a conexão voltar.

```
RegisterUserUseCase ──IEventPublisher──▶ OutboxEventPublisher ──▶ shared.outbox_messages (PENDING)
   (mesma transação do usuário)                                          │
                                                       a cada 2 s, o OutboxProcessor lê
                                                                          ▼
                       consumer ◀── fila ◀── exchange ◀── RabbitMqPublisher   →  marca PUBLISHED
```

**Com a Clean Architecture, o caso de uso quase não muda.** Ele continua pedindo um
`IEventPublisher`. Só a implementação troca, na `Infrastructure`: sai o `RabbitMqPublisher`, entra
o `OutboxEventPublisher`. A única mudança no `RegisterUserUseCase` é **quando** ele chama o
`PublishAsync` (seção 8).

**Termos novos:**

- **Outbox** ("caixa de saída"): a tabela onde os eventos esperam para ser enviados.
- **Worker**: um programa que fica rodando em segundo plano, sem esperar ninguém chamar. O nosso é
  o `OutboxProcessor`, um `BackgroundService` (você já usou um no consumer).
- **Polling**: perguntar de tempos em tempos "tem algo novo?". O worker pergunta ao banco a cada 2
  segundos.
- **Entrega "pelo menos uma vez"** (*at-least-once*): o Outbox garante que o evento **chega**, mas
  em casos raros ele pode chegar **duas vezes** (veja "Para pensar"). Nunca "zero vezes".

Testei todo o código abaixo numa cópia do projeto, com um banco temporário e um *virtual host*
separado no RabbitMQ (já apagados). Compila sem avisos e os resultados são exatamente os de "Como
testar".

**Arquivos deste passo:**

| Arquivo | O que é |
|---------|---------|
| `src/Infrastructure/Infrastructure.csproj` | ✏️ Pacote `Microsoft.Extensions.Hosting.Abstractions` |
| `src/Infrastructure/Outbox/OutboxMessage.cs` | 🆕 Uma linha da tabela + o enum `OutboxStatus` |
| `src/Infrastructure/Persistence/Configurations/OutboxMessageConfiguration.cs` | 🆕 Mapeamento de `shared.outbox_messages` |
| `src/Infrastructure/Persistence/ApplicationDbContext.cs` | ✏️ `DbSet<OutboxMessage>` |
| `src/Infrastructure/Outbox/OutboxEventPublisher.cs` | 🆕 O novo `IEventPublisher`: grava na tabela |
| `src/Infrastructure/Messaging/RabbitMqPublisher.cs` | ✏️ Deixa de ser `IEventPublisher`: envia o JSON pronto |
| `src/Infrastructure/Outbox/OutboxProcessor.cs` | 🆕 O worker que envia as pendentes |
| `src/Infrastructure/InfrastructureDependencyInjection.cs` | ✏️ Troca a implementação + liga o worker |
| `src/Application/UseCases/Users/RegisterUserUseCase.cs` | ✏️ Publica **antes** do `SaveChanges` |
| `src/Application/Services/IEventPublisher.cs` | ✏️ Só o comentário |
| `src/Infrastructure/Migrations/..._AddOutbox.cs` | 🆕 Gerada pelo `dotnet ef` |

O consumer (`UserRegisteredConsumer`) **não muda**: a mensagem que chega na fila é a mesma de antes.

---

### 1. O pacote

O worker é um `BackgroundService`, que mora no pacote de *hosting* do .NET. A `Api` já tem (é um
projeto web), mas a `Infrastructure` não:

```bash
dotnet add src/Infrastructure/Infrastructure.csproj package Microsoft.Extensions.Hosting.Abstractions --version 10.0.15
```

**Por que o worker fica na `Infrastructure`, e não na `Api` como o consumer?** O consumer é uma
porta de **entrada** (recebe mensagens, como o Controller recebe HTTP). O worker é um detalhe de
**saída**: ler uma tabela do Postgres e mandar para o RabbitMQ. Os dois são assuntos da
`Infrastructure`, e o `Application` nem sabe que ele existe.

---

### 2. Uma linha da caixa de saída

**Onde:** `src/Infrastructure/Outbox/OutboxMessage.cs` (pasta nova `Outbox`).

```csharp
namespace Infrastructure.Outbox;

// Uma linha da tabela shared.outbox_messages: um evento esperando para ser enviado ao RabbitMQ.
// Não é do Domain: é um detalhe de como a gente entrega mensagens, por isso mora na Infrastructure.
public sealed class OutboxMessage
{
    public Guid Id { get; private set; }                     // o mesmo EventId do evento
    public string EventType { get; private set; } = null!;   // a routing key, ex.: "users.user-registered"
    public string Payload { get; private set; } = null!;     // o evento em JSON, pronto para enviar
    public DateTimeOffset OccurredOn { get; private set; }
    public OutboxStatus Status { get; private set; }
    public int AttemptCount { get; private set; }            // quantas vezes tentamos enviar
    public string? LastError { get; private set; }           // o erro da última tentativa que falhou
    public DateTimeOffset? ProcessedOn { get; private set; } // quando foi enviado com sucesso

    private OutboxMessage() { } // usado só pelo EF Core

    public OutboxMessage(Guid id, string eventType, string payload, DateTimeOffset occurredOn)
    {
        Id = id;
        EventType = eventType;
        Payload = payload;
        OccurredOn = occurredOn;
        Status = OutboxStatus.Pending; // nasce esperando o OutboxProcessor
    }

    public void MarkPublished(DateTimeOffset now)
    {
        Status = OutboxStatus.Published;
        ProcessedOn = now;
        AttemptCount++;
        LastError = null;
    }

    public void MarkAttemptFailed(string error)
    {
        // Continua PENDING: o OutboxProcessor tenta de novo na próxima rodada.
        AttemptCount++;
        LastError = error.Length > 2000 ? error[..2000] : error; // a coluna aceita até 2000
    }
}

// Os mesmos valores do DOMAIN shared.outbox_status do schema.sql.
// Processing e Failed ainda não são usados: chegam quando tivermos vários workers e mensagens com defeito.
public enum OutboxStatus
{
    Pending,
    Processing,
    Published,
    Failed
}
```

- **Não é uma entidade do `Domain`.** Ninguém no negócio fala de "mensagem de outbox": é o jeito
  que a gente encontrou para entregar eventos. Por isso não herda de `Entity` e mora na
  `Infrastructure`.
- **`Id` é o próprio `EventId`.** Assim, a mesma identidade acompanha o evento do começo ao fim: na
  tabela, no `MessageId` do RabbitMQ e, no próximo passo, no Inbox.
- **`EventType` guarda a routing key** (`users.user-registered`). É tudo o que o worker precisa
  saber para entregar no lugar certo.
- **O `Payload` já é o JSON pronto.** O worker não precisa saber que tipo de evento é: ele só lê o
  texto e manda.
- **`MarkAttemptFailed` não muda o status.** A mensagem continua `PENDING` e é tentada de novo.

---

### 3. O mapeamento

**Onde:** `src/Infrastructure/Persistence/Configurations/OutboxMessageConfiguration.cs`.

```csharp
using System.Text.Json;
using Infrastructure.Outbox;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Infrastructure.Persistence.Configurations;

// Tabela shared.outbox_messages (igual ao db/schema.sql, só com as colunas que este passo usa).
public sealed class OutboxMessageConfiguration : IEntityTypeConfiguration<OutboxMessage>
{
    public void Configure(EntityTypeBuilder<OutboxMessage> builder)
    {
        builder.ToTable("outbox_messages", "shared", t =>
        {
            t.HasCheckConstraint("ck_outbox_messages_status", "status IN ('PENDING', 'PROCESSING', 'PUBLISHED', 'FAILED')");
            t.HasCheckConstraint("ck_outbox_messages_attempt_count", "attempt_count >= 0");
            // Publicada sem data de envio não faz sentido: o banco recusa.
            t.HasCheckConstraint("ck_outbox_messages_published_processed_on", "status <> 'PUBLISHED' OR processed_on IS NOT NULL");
        });

        builder.HasKey(m => m.Id);
        builder.Property(m => m.Id).ValueGeneratedNever(); // o id é o EventId, gerado no C# (D2)

        builder.Property(m => m.EventType).HasMaxLength(256);
        builder.Property(m => m.LastError).HasMaxLength(2000);

        // Enum salvo como texto em UPPER_SNAKE (decisão D3): Pending -> "PENDING".
        builder.Property(m => m.Status)
            .HasConversion(
                status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()),
                text => Enum.Parse<OutboxStatus>(text.Replace("_", ""), true))
            .HasMaxLength(20);

        // O OutboxProcessor pergunta "quais estão pendentes, das mais antigas para as mais novas?"
        // a cada 2 segundos. Este índice só guarda as pendentes, então fica pequeno e rápido.
        builder.HasIndex(m => m.OccurredOn)
            .HasDatabaseName("ix_outbox_messages_pending")
            .HasFilter("status = 'PENDING'");
    }
}
```

- **Só as colunas que este passo usa.** O `schema.sql` também tem `producer_module`,
  `correlation_id`, `claim_id`, `next_attempt_on`... Elas chegam quando forem precisas (várias
  instâncias do worker, espera entre tentativas, rastreio).
- **O status segue a decisão D3:** enum no C#, texto `PENDING` no banco, com um `CHECK` que só
  aceita os 4 valores do `DOMAIN shared.outbox_status`.
- **Índice parcial (`HasFilter`):** só as linhas `PENDING` entram no índice. Depois de enviadas,
  elas saem dele. Com milhões de mensagens já enviadas, a pergunta "quais estão pendentes?"
  continua rápida.

**Onde:** `src/Infrastructure/Persistence/ApplicationDbContext.cs`. O `using` no topo e o `DbSet`
junto dos outros:

```csharp
using Infrastructure.Outbox;
```

```csharp
    public DbSet<OutboxMessage> OutboxMessages => Set<OutboxMessage>();
```

---

### 4. O novo `IEventPublisher`: grava na tabela

**Onde:** `src/Infrastructure/Outbox/OutboxEventPublisher.cs`.

```csharp
using System.Text.Json;
using Application.Events;
using Application.Services;
using Infrastructure.Persistence;

namespace Infrastructure.Outbox;

// A nova implementação do IEventPublisher. Ela NÃO fala com o RabbitMQ: só anota o evento na
// tabela shared.outbox_messages. Como usa o mesmo ApplicationDbContext do caso de uso, a linha é
// gravada no MESMO SaveChanges (e na mesma transação) do usuário. Ou os dois ficam, ou nenhum.
public sealed class OutboxEventPublisher(ApplicationDbContext db) : IEventPublisher
{
    public Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent
    {
        var payload = JsonSerializer.Serialize(integrationEvent, JsonSerializerOptions.Web); // JSON em camelCase

        db.OutboxMessages.Add(new OutboxMessage(integrationEvent.EventId, routingKey, payload, integrationEvent.OccurredOn));

        return Task.CompletedTask; // nada vai para o banco aqui: quem grava é o IUnitOfWork.SaveChangesAsync
    }
}
```

Repare que ele **não grava nada**: só faz um `Add`, igual aos repositórios. Quem grava é o
`IUnitOfWork.SaveChangesAsync`, no caso de uso. É isso que coloca o evento na mesma transação do
perfil e das preferências.

---

### 5. Quem envia ao RabbitMQ

**Onde:** `src/Infrastructure/Messaging/RabbitMqPublisher.cs` (substitui tudo).

```csharp
using System.Text;
using RabbitMQ.Client;

namespace Infrastructure.Messaging;

// Envia para o RabbitMQ uma mensagem que já está pronta (em JSON). Quem chama é o OutboxProcessor.
// Quem publica não sabe quem vai ler: só entrega na "agência" (exchange) com um endereço (routing key).
public sealed class RabbitMqPublisher(IConnection connection)
{
    // A exchange de todos os eventos do sistema. "topic" = entrega pela routing key (ex.: "users.user-registered").
    public const string EventsExchange = "ecommerce.events";

    public async Task PublishAsync(string routingKey, Guid messageId, string payload, CancellationToken cancellationToken)
    {
        // Um canal por publicação: simples e seguro (um canal não deve ser usado por duas threads ao mesmo tempo).
        // Publisher confirms ligado: o BasicPublishAsync só termina quando o RabbitMQ confirma que recebeu.
        await using var channel = await connection.CreateChannelAsync(
            new CreateChannelOptions(publisherConfirmationsEnabled: true, publisherConfirmationTrackingEnabled: true),
            cancellationToken);

        // Declarar é idempotente: cria se não existir, não faz nada se já existir igual.
        // durable = a exchange sobrevive a um restart do RabbitMQ.
        await channel.ExchangeDeclareAsync(EventsExchange, ExchangeType.Topic, durable: true, cancellationToken: cancellationToken);

        var properties = new BasicProperties
        {
            ContentType = "application/json",
            MessageId = messageId.ToString(), // o EventId: o Inbox vai usar para não processar duas vezes
            Persistent = true // a mensagem é gravada em disco: sobrevive a um restart do RabbitMQ
        };

        await channel.BasicPublishAsync(EventsExchange, routingKey, mandatory: false, basicProperties: properties,
            body: Encoding.UTF8.GetBytes(payload), cancellationToken: cancellationToken);
    }
}
```

O que mudou em relação ao passo do RabbitMQ:

- **Não implementa mais o `IEventPublisher`.** Agora quem implementa é o `OutboxEventPublisher`.
  O `RabbitMqPublisher` virou uma ferramenta interna da `Infrastructure`, usada só pelo worker.
- **Recebe o JSON pronto** (`payload`) e o `messageId`, em vez do objeto do evento. O JSON foi
  montado lá no `OutboxEventPublisher` e guardado na tabela.
- **Recebe um `CancellationToken`**, para o worker poder parar no meio quando a API desliga.

---

### 6. O worker

**Onde:** `src/Infrastructure/Outbox/OutboxProcessor.cs`.

```csharp
using Infrastructure.Messaging;
using Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Infrastructure.Outbox;

// O "carteiro" do Outbox: a cada 2 segundos, pega as mensagens pendentes e envia para o RabbitMQ.
// Se o RabbitMQ estiver fora do ar, a mensagem continua PENDING e é tentada de novo na próxima rodada.
public sealed class OutboxProcessor(
    IServiceScopeFactory scopeFactory,
    RabbitMqPublisher publisher,
    TimeProvider clock,
    ILogger<OutboxProcessor> logger) : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(2);
    private const int BatchSize = 20; // no máximo 20 mensagens por rodada

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // PeriodicTimer = um despertador que toca a cada 2 segundos, até a API desligar.
        using var timer = new PeriodicTimer(Interval);
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    await PublishPendingAsync(stoppingToken);
                }
                catch (Exception exception) when (exception is not OperationCanceledException)
                {
                    // Erro inesperado (ex.: o banco caiu). Registra e tenta de novo na próxima rodada,
                    // em vez de derrubar o processador para sempre.
                    logger.LogError(exception, "Falha na rodada do Outbox");
                }
            }
        }
        catch (OperationCanceledException)
        {
            // A API está desligando: sair do loop é o esperado.
        }
    }

    private async Task PublishPendingAsync(CancellationToken cancellationToken)
    {
        // O BackgroundService vive a aplicação inteira, mas o ApplicationDbContext é "um por requisição"
        // (Scoped). Por isso criamos um escopo novo a cada rodada, como se fosse uma requisição.
        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();

        var messages = await db.OutboxMessages
            .Where(m => m.Status == OutboxStatus.Pending)
            .OrderBy(m => m.OccurredOn) // as mais antigas primeiro: os eventos saem na ordem em que aconteceram
            .Take(BatchSize)
            .ToListAsync(cancellationToken);

        foreach (var message in messages)
        {
            try
            {
                await publisher.PublishAsync(message.EventType, message.Id, message.Payload, cancellationToken);
                message.MarkPublished(clock.GetUtcNow());
                logger.LogInformation("Outbox: evento {EventType} {EventId} enviado", message.EventType, message.Id);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                message.MarkAttemptFailed(exception.Message);
                logger.LogWarning("Outbox: falha ao enviar {EventId} (tentativa {Attempt}): {Error}",
                    message.Id, message.AttemptCount, exception.Message);
                await db.SaveChangesAsync(cancellationToken);
                break; // o RabbitMQ provavelmente está fora: nem tenta as próximas, espera a próxima rodada
            }

            // Grava logo depois de cada envio. Se a API cair entre o envio e esta linha, a mensagem
            // continua PENDING e será enviada DE NOVO: o consumer pode receber repetida (o Inbox resolve).
            await db.SaveChangesAsync(cancellationToken);
        }
    }
}
```

- **`PeriodicTimer`**: um despertador do .NET que toca a cada 2 segundos. O `while` acorda, envia o
  que estiver pendente e volta a dormir, até a API desligar.
- **`IServiceScopeFactory`**: o worker vive enquanto a API estiver de pé (é `Singleton`), mas o
  `ApplicationDbContext` é "um por requisição" (`Scoped`). Pedir o `DbContext` direto no construtor
  daria erro. Então, a cada rodada, o worker abre um escopo novo, como se fosse uma requisição, e
  pega um `DbContext` novinho.
- **`OrderBy(m => m.OccurredOn)`**: os eventos saem na ordem em que aconteceram.
- **O `break` na falha:** se o RabbitMQ está fora do ar, não adianta tentar as outras 19 mensagens.
  A rodada para ali, e a próxima tenta de novo, a partir da mesma mensagem.
- **O `SaveChangesAsync` depois de cada envio** marca a mensagem como `PUBLISHED` logo em seguida.
  Mesmo assim, existe uma janelinha entre enviar e gravar. O que acontece se a API cair bem ali está
  em "Para pensar".
- **O `try/catch` de fora** impede que um erro inesperado (o Postgres caiu, por exemplo) mate o
  worker para sempre. Ele registra o erro e tenta de novo na próxima rodada.

---

### 7. Trocar a implementação

**Onde:** `src/Infrastructure/InfrastructureDependencyInjection.cs`. Acrescente o `using` no topo:

```csharp
using Infrastructure.Outbox;
```

E, no bloco do RabbitMQ, **troque** a linha:

```csharp
        services.AddSingleton<IEventPublisher, RabbitMqPublisher>();
```

por estas:

```csharp
        services.AddSingleton<RabbitMqPublisher>();

        // --- Outbox --------------------------------------------------------------
        // O caso de uso pede IEventPublisher e recebe o OutboxEventPublisher: o evento vai para a
        // tabela, na mesma transação. Scoped porque usa o ApplicationDbContext da requisição.
        services.AddScoped<IEventPublisher, OutboxEventPublisher>();
        // O "carteiro": roda em segundo plano e envia as mensagens pendentes para o RabbitMQ.
        services.AddHostedService<OutboxProcessor>();
```

É a "vaga de emprego" da Clean Architecture funcionando: o `RegisterUserUseCase` pede um
`IEventPublisher`, e agora quem é contratado para a vaga é o `OutboxEventPublisher`. O caso de uso
não fica sabendo da troca.

**Por que `Scoped` agora, se antes era `Singleton`?** O `RabbitMqPublisher` só guardava a conexão
(que é `Singleton`). O `OutboxEventPublisher` usa o `ApplicationDbContext`, que é `Scoped`: ele
precisa ser o **mesmo** `DbContext` do caso de uso, senão a linha não entraria no mesmo
`SaveChanges`.

---

### 8. Publicar **antes** de gravar

**Onde:** `src/Application/UseCases/Users/RegisterUserUseCase.cs`. Hoje o fim do método está assim:

```csharp
        // 4. Perfil e preferências: os repositórios anotam, o Unit of Work grava.
        profileRepository.Add(Profile.Create(userId, now));
```

Troque por isto:

```csharp
        // 4. Perfil e preferências: os repositórios anotam.
        profileRepository.Add(Profile.Create(userId, now));
        notificationPreferencesRepository.Add(NotificationPreferences.CreateDefault(userId, now));

        // 5. O aviso para o resto do sistema também só é anotado (Outbox): vira uma linha na tabela
        //    shared.outbox_messages, gravada JUNTO com o perfil. Quem envia ao RabbitMQ é o OutboxProcessor.
        await eventPublisher.PublishAsync(
            UserRegisteredIntegrationEventV1.RoutingKey,
            new UserRegisteredIntegrationEventV1(Guid.CreateVersion7(), userId, now));

        // 6. Um SaveChanges só grava perfil, preferências e o evento. O Commit confirma tudo,
        //    junto com o login que o Identity já tinha gravado.
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
```

**Por que a ordem mudou:** antes, publicar era enviar ao RabbitMQ, então tinha que ser **depois**
do Commit (para não avisar de um usuário que não foi salvo). Agora, publicar é só **anotar** no
`DbContext`. Tem que ser **antes** do `SaveChangesAsync`, para a linha do outbox ir junto com o
perfil e as preferências. Se o `PublishAsync` ficasse depois do Commit, a linha seria anotada e
nunca gravada.

**Onde:** `src/Application/Services/IEventPublisher.cs`. Só o comentário muda, para lembrar dessa
regra a quem usar a interface:

```csharp
using Application.Events;

namespace Application.Services;

// O que o Application precisa para avisar o resto do sistema. Ele não sabe que é RabbitMQ, nem Outbox:
// quem implementa é a Infrastructure (OutboxEventPublisher). O evento só é gravado quando o
// IUnitOfWork.SaveChangesAsync rodar, então chame ANTES dele, dentro da transação.
public interface IEventPublisher
{
    Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent;
}
```

---

### 9. A migration

Crie a migration com o script (ele confere o nome, compila e só cria se o modelo mudou):

```bash
./scripts/new-migration.sh AddOutbox
```

São dois scripts, um para cada momento: o `new-migration.sh` **cria** o arquivo da migration, e o
`migration.sh` **aplica** no banco. Se você rodar o `migration.sh` antes de criar a migration, ele
avisa e para.

Antes de aplicar, abra o arquivo gerado e confira se o `Up` tem exatamente isto:

- `EnsureSchema("shared")`: o schema novo.
- `CreateTable("outbox_messages")` com as 8 colunas e os 3 `CheckConstraint`.
- `CreateIndex("ix_outbox_messages_pending")` com `filter: "status = 'PENDING'"`.

Depois, aplique:

```bash
./scripts/migration.sh
```

---

### Como testar

Suba a API com `./scripts/start-api.sh`. Num segundo terminal, deixe esta consulta à mão (ela mostra
a caixa de saída):

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "select left(id::text, 13) as id, event_type, status, attempt_count, left(last_error, 40) as last_error, processed_on from shared.outbox_messages order by occurred_on"
```

**1. O caminho feliz.** Cadastre alguém e rode a consulta logo em seguida:

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"maria.silva","email":"maria@example.com","password":"Senha123"}'
```

- Logo depois do `201`, a linha pode aparecer como `PENDING`, com `attempt_count` 0.
- Uns 2 segundos depois, ela vira `PUBLISHED`, com `processed_on` preenchido.
- No log da API aparecem duas linhas: a do consumer e a do worker.

```
[19:27:28 INF] Carrinho seria aberto para o usuário 01a20a85-757b-... (evento 01a20a85-7661-...)
[19:27:28 INF] Outbox: evento users.user-registered 01a20a85-7661-... enviado
```

**2. O teste que importa: RabbitMQ fora do ar.** É o mesmo teste do passo anterior, que perdia o
aviso da Ana:

```bash
docker stop ecommerce-rabbitmq
```

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"ana.lima","email":"ana@example.com","password":"Senha123"}'
```

No meu teste:

1. A resposta foi **201**, e não mais 500. O cadastro não depende mais do RabbitMQ.
2. A linha da Ana ficou `PENDING`, com o `attempt_count` subindo de 2 em 2 segundos e o
   `last_error` com `Already closed...`. O log mostra um aviso por tentativa:

   ```
   [19:27:34 WRN] Outbox: falha ao enviar 01a20a85-8c09-... (tentativa 1): Already closed: ...
   ```

3. Religue o RabbitMQ:

   ```bash
   docker start ecommerce-rabbitmq
   ```

4. Assim que ele ficou `healthy`, o worker enviou na próxima rodada. No meu teste, foi na tentativa
   10. A linha virou `PUBLISHED` e o consumer abriu o carrinho dela:

   ```
   [19:27:52 INF] Carrinho seria aberto para o usuário 01a20a85-8bc4-... (evento 01a20a85-8c09-...)
   ```

O aviso que antes se perdia agora só **atrasa**.

**3. A transação cobre o evento também (desafio).** Faça o teste da tabela renomeada, do passo do
cadastro:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c 'alter table users.profiles rename to profiles_off'
```

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"teste.rollback","email":"rollback@example.com","password":"Senha123"}'
```

Volta 500, e a consulta da caixa de saída **não** ganha linha nova: o rollback desfez o usuário
**e** o evento juntos. **Não esqueça de desfazer:**

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c 'alter table users.profiles_off rename to profiles'
```

**4. Nada mais mudou.** Cadastro repetido continua `409`, e a corrida com 20 cadastros do mesmo
e-mail continua dando 1 × 201 e 19 × 409, com **um** evento só na caixa de saída.

---

### Para pensar (vai voltar nos próximos passos)

**1. A janelinha entre enviar e gravar (→ Inbox).** O worker envia a mensagem e **só depois**
marca `PUBLISHED`. Se a API cair exatamente entre as duas coisas, a mensagem já está no RabbitMQ,
mas continua `PENDING` no banco. Quando a API voltar, o worker envia **de novo**. O consumer recebe
o mesmo evento duas vezes, com o mesmo `EventId`. Para o log, tudo bem. Para "abrir carrinho",
seriam dois carrinhos. Não tem como fechar essa janela do lado de quem envia. Quem resolve é quem
recebe, anotando os `EventId` que já processou: é o **Inbox**, o próximo passo.

**2. Dois workers ao mesmo tempo (→ Concorrência).** Se a API rodar em duas máquinas, os dois
`OutboxProcessor` leem as mesmas linhas `PENDING` e enviam tudo em dobro. É para isso que existem o
status `PROCESSING` e as colunas `claim_id` e `claimed_on` no `schema.sql`: um worker "reserva" as
linhas antes de enviar.

**3. Tentar de 2 em 2 segundos para sempre (→ Circuit Breaker).** Com o RabbitMQ fora por uma hora,
são 1.800 tentativas e 1.800 avisos no log, todas com a mesma resposta. Faria mais sentido esperar
cada vez mais entre as tentativas, ou parar de tentar por um tempo. É a ideia da coluna
`next_attempt_on` e do Circuit Breaker.

---

## Histórico

_(resumo de uma linha de cada passo concluído)_

- Base do projeto: produtos (`/api/v1/products`) e cadastro de usuário (`/api/v1/auth/register`, TASK-001 fatia 1) com Identity, Problem Details (RFC 9457), Serilog no console e cadastros simultâneos respondendo 409.
- Clean Architecture: casos de uso com `IUseCase` (Input/Output + `Result`), repositórios, `IUnitOfWork` e `IIdentityService` no `Application`; implementações na `Infrastructure`; erros nos catálogos `UserErrors` e `ProductErrors` (D7).
- RabbitMQ (TASK-001 fatia 2): `UserRegisteredIntegrationEventV1` publicado por `IEventPublisher` → `RabbitMqPublisher`, exchange `ecommerce.events`, fila `cart.user-registered` e o `UserRegisteredConsumer`.
