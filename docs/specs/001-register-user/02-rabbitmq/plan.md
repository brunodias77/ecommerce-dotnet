# Passo 02 — Plano: RabbitMQ, avisar o resto do sistema

**Spec:** [spec.md](spec.md) · **Decisões gerais:** [decisions.md](../../../decisions.md)

> ✅ Passo concluído. O tutorial original deste passo não foi guardado no git. Este plano foi
> **reconstruído** a partir do código do primeiro commit e do que o passo do Outbox conta sobre ele.
> O código abaixo é o daquela época (antes do Outbox) e compila sem avisos, mas não foi testado de
> novo de ponta a ponta. Os passos seguintes mudam parte dele.

---

## Visão geral

```
RegisterUserUseCase ──IEventPublisher──▶ RabbitMqPublisher ──▶ exchange "ecommerce.events" (topic)
     (depois do Commit)                                                │ binding: "users.user-registered"
                                                                       ▼
                                   UserRegisteredConsumer ◀── fila "cart.user-registered"
                                   (log: "Carrinho seria aberto...")  ──▶ ack
```

**Termos novos:**

- **Mensageria**: partes do sistema conversando por mensagens, sem uma chamar a outra diretamente.
- **Exchange**: a "agência dos Correios". Quem publica entrega a mensagem **na exchange**, nunca
  direto numa fila. A exchange decide para quais filas ela vai.
- **Fila** (*queue*): a "caixa postal" de quem consome. Cada módulo interessado tem a sua.
- **Routing key**: o "endereço" escrito na mensagem (`users.user-registered`).
- **Binding**: a regra "mensagens com este endereço vão para esta fila".
- **Exchange `topic`**: entrega pela routing key e aceita curingas (`users.*` pegaria todos os
  eventos de usuário).
- **Consumer**: quem lê a fila. O nosso é um `BackgroundService`, uma tarefa que roda em segundo
  plano enquanto a API estiver de pé.
- **`ack`**: "recebi e processei, pode apagar". Sem `ack`, a mensagem continua na fila.
- **Evento de integração**: um aviso que **sai** do módulo e vira contrato com os outros. Por isso
  o `V1` no nome: se o formato mudar, nasce um `V2`, e quem lê o `V1` não quebra.

**Arquivos deste passo:**

| Arquivo | Camada | O que é |
|---------|--------|---------|
| `src/Infrastructure/Infrastructure.csproj` | Infrastructure | ✏️ Pacote `RabbitMQ.Client` |
| `src/Api/appsettings.json` | Api | ✏️ Connection string `rabbitmq` |
| `src/Application/Events/IIntegrationEvent.cs` | Application | 🆕 O que todo evento de integração tem |
| `src/Application/Events/UserRegisteredIntegrationEventV1.cs` | Application | 🆕 O evento "usuário cadastrado" |
| `src/Application/Services/IEventPublisher.cs` | Application | 🆕 "Avise o resto do sistema" |
| `src/Infrastructure/Messaging/RabbitMqPublisher.cs` | Infrastructure | 🆕 O `IEventPublisher` com RabbitMQ |
| `src/Infrastructure/InfrastructureDependencyInjection.cs` | Infrastructure | ✏️ Conexão + publisher |
| `src/Application/UseCases/Users/RegisterUserUseCase.cs` | Application | ✏️ Publica depois do Commit |
| `src/Api/Consumers/UserRegisteredConsumer.cs` | Api | 🆕 O "módulo Cart" escutando |
| `src/Api/Program.cs` | Api | ✏️ Liga o consumer |

---

## 1. O pacote e a configuração

O RabbitMQ já sobe pelo `docker/docker-compose.yaml` (porta `5672` para a API e `15672` para o painel).

```bash
dotnet add src/Infrastructure/Infrastructure.csproj package RabbitMQ.Client --version 7.1.2
```

`RabbitMQ.Client` é o cliente oficial do RabbitMQ para .NET. A versão 7 é toda assíncrona
(`...Async`).

**Onde:** `src/Api/appsettings.json`, dentro de `ConnectionStrings`:

```json
"rabbitmq": "amqp://guest:guest@localhost:5672"
```

---

## 2. O evento (Application)

**Onde:** `src/Application/Events/IIntegrationEvent.cs`.

```csharp
namespace Application.Events;

// Todo evento de integração (aviso que viaja pelo RabbitMQ para outros módulos) tem estes dois campos.
public interface IIntegrationEvent
{
    Guid EventId { get; }               // identidade da mensagem
    DateTimeOffset OccurredOn { get; }  // quando aconteceu
}
```

**Onde:** `src/Application/Events/UserRegisteredIntegrationEventV1.cs`.

```csharp
namespace Application.Events;

// "Um usuário se cadastrou." V1 = versão 1 do formato.
// Sem e-mail no conteúdo (TASK-001): quem precisar, busca pelo UserId.
public sealed record UserRegisteredIntegrationEventV1(Guid EventId, Guid UserId, DateTimeOffset OccurredOn) : IIntegrationEvent
{
    public const string RoutingKey = "users.user-registered";
}
```

- **Por que no `Application`, e não no `Domain`?** O evento de integração é um **contrato com
  outros módulos**, não uma regra do negócio. O evento de domínio (`IDomainEvent`) é outra coisa: ele
  vive dentro do módulo.
- **Por que sem e-mail?** Mensagens ficam guardadas em filas, logs e painéis. Quanto menos dado
  pessoal viajar, melhor. Quem precisar do e-mail busca pelo `UserId`.
- **A `RoutingKey` mora no próprio evento**, para quem publica e quem consome usarem o mesmo texto.

**Onde:** `src/Application/Services/IEventPublisher.cs`.

```csharp
using Application.Events;

namespace Application.Services;

// O que o Application precisa para avisar o resto do sistema. Ele não sabe que é RabbitMQ:
// quem implementa é a Infrastructure (RabbitMqPublisher).
public interface IEventPublisher
{
    Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent;
}
```

Mesma ideia do `IUnitOfWork` e do `IIdentityService`: o `Application` descreve **o que** precisa, a
`Infrastructure` decide **como**.

---

## 3. Quem publica (Infrastructure)

**Onde:** `src/Infrastructure/Messaging/RabbitMqPublisher.cs`.

```csharp
using System.Text.Json;
using Application.Events;
using Application.Services;
using RabbitMQ.Client;

namespace Infrastructure.Messaging;

// A implementação do IEventPublisher com RabbitMQ. Quem publica não sabe quem vai ler:
// só entrega na "agência" (exchange) com um endereço (routing key).
public sealed class RabbitMqPublisher(IConnection connection) : IEventPublisher
{
    // A exchange de todos os eventos do sistema. "topic" = entrega pela routing key (ex.: "users.user-registered").
    public const string EventsExchange = "ecommerce.events";

    public async Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent
    {
        // Um canal por publicação: simples e seguro (um canal não deve ser usado por duas threads ao mesmo tempo).
        // Publisher confirms ligado: o BasicPublishAsync só termina quando o RabbitMQ confirma que recebeu.
        await using var channel = await connection.CreateChannelAsync(
            new CreateChannelOptions(publisherConfirmationsEnabled: true, publisherConfirmationTrackingEnabled: true));

        // Declarar é idempotente: cria se não existir, não faz nada se já existir igual.
        // durable = a exchange sobrevive a um restart do RabbitMQ.
        await channel.ExchangeDeclareAsync(EventsExchange, ExchangeType.Topic, durable: true);

        // O evento vira JSON em camelCase: {"eventId": "...", "userId": "...", "occurredOn": "..."}.
        var body = JsonSerializer.SerializeToUtf8Bytes(integrationEvent, JsonSerializerOptions.Web);

        var properties = new BasicProperties
        {
            ContentType = "application/json",
            MessageId = integrationEvent.EventId.ToString(), // identidade da mensagem
            Persistent = true // a mensagem é gravada em disco: sobrevive a um restart do RabbitMQ
        };

        await channel.BasicPublishAsync(EventsExchange, routingKey, mandatory: false, basicProperties: properties, body: body);
    }
}
```

- **Conexão x canal.** A **conexão** é a linha telefônica (cara de abrir, uma só para a API inteira).
  O **canal** é uma conversa dentro dessa linha (barato). Por isso a conexão é recebida pronta e o
  canal é aberto a cada publicação.
- **Publisher confirms.** Sem eles, o `BasicPublishAsync` termina assim que a mensagem sai da sua
  máquina, mesmo que o RabbitMQ nunca a receba. Com eles, termina só quando o RabbitMQ diz "recebi".
- **`JsonSerializerOptions.Web`** = JSON em camelCase, o padrão da web. O consumer usa a mesma opção
  para ler.

**Onde:** `src/Infrastructure/InfrastructureDependencyInjection.cs`. O `using` no topo e o bloco no
fim do método, antes do `return services;`:

```csharp
using Infrastructure.Messaging;
using RabbitMQ.Client;
```

```csharp
        // --- RabbitMQ ------------------------------------------------------------
        string rabbitMqUri = configuration.GetConnectionString("rabbitmq") ?? "amqp://guest:guest@localhost:5672";
        // Uma conexão só para a aplicação inteira: abrir conexão é caro (é como abrir uma linha telefônica).
        // Singleton = criada uma vez, na primeira vez que alguém pedir, e reaproveitada até a API desligar.
        services.AddSingleton(_ =>
        {
            var factory = new ConnectionFactory { Uri = new Uri(rabbitMqUri), ClientProvidedName = "ecommerce-api" };
            // O DI não tem fábrica assíncrona, por isso o GetAwaiter().GetResult(). Roda uma vez só, na subida.
            return factory.CreateConnectionAsync().GetAwaiter().GetResult();
        });
        // Singleton também: o publisher só guarda a conexão, que já é Singleton.
        services.AddSingleton<IEventPublisher, RabbitMqPublisher>();
```

`ClientProvidedName` é o nome que aparece no painel, na aba **Connections**. Ajuda a saber quem é quem.

---

## 4. Publicar depois do Commit (Application)

**Onde:** `src/Application/UseCases/Users/RegisterUserUseCase.cs`. O construtor ganha o
`IEventPublisher eventPublisher` (junto dos outros parâmetros) e o `using Application.Events;`. O
fim do método fica assim:

```csharp
        var userId = created.Value;

        // 4. Perfil e preferências: os repositórios anotam, o Unit of Work grava.
        profileRepository.Add(Profile.Create(userId, now));
        notificationPreferencesRepository.Add(NotificationPreferences.CreateDefault(userId, now));
        await unitOfWork.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);

        // 5. Só DEPOIS do Commit avisa o resto do sistema: não dá para avisar de um usuário que não foi salvo.
        await eventPublisher.PublishAsync(
            UserRegisteredIntegrationEventV1.RoutingKey,
            new UserRegisteredIntegrationEventV1(Guid.CreateVersion7(), userId, now));

        return Result.Success(new RegisterUserOutput(userId, email));
```

**Por que depois do Commit?** Se publicasse antes e o Commit falhasse, o Cart abriria um carrinho
para um usuário que não existe. Mas publicar depois também tem um buraco, e ele aparece no teste 3.

---

## 5. Quem escuta (Api)

**Onde:** `src/Api/Consumers/UserRegisteredConsumer.cs` (pasta nova `Consumers`).

```csharp
using System.Text.Json;
using Application.Events;
using Infrastructure.Messaging;
using RabbitMQ.Client;
using RabbitMQ.Client.Events;

namespace Api.Consumers;

// Faz o papel do módulo Cart: escuta "usuário cadastrado". Por enquanto só escreve no log;
// abrir o carrinho de verdade vem quando o módulo Cart existir.
// BackgroundService = uma tarefa que roda em segundo plano enquanto a API estiver de pé.
public sealed class UserRegisteredConsumer(IConnection connection, ILogger<UserRegisteredConsumer> logger)
    : BackgroundService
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

                logger.LogInformation("Carrinho seria aberto para o usuário {UserId} (evento {EventId})", message.UserId, message.EventId);

                // ack = "recebi e processei, pode apagar da fila".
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

- **Quem cria a fila é quem consome.** O publisher só conhece a exchange. Cada módulo declara a
  sua fila e o seu binding. Um módulo novo (ex.: e-mail) cria a fila dele sem mexer no cadastro.
- **Declarar dos dois lados** (a exchange aparece no publisher e no consumer) evita depender de quem
  sobe primeiro. Como declarar é idempotente, não faz mal repetir.
- **`prefetchCount: 10`**: o RabbitMQ entrega no máximo 10 mensagens sem `ack` ao mesmo tempo. Sem
  limite, ele empurraria a fila inteira para a memória da API.
- **`autoAck: false`**: se a API cair no meio do processamento, a mensagem sem `ack` volta para a
  fila. Com `autoAck: true`, ela sairia da fila na hora da entrega, e se perderia.
- **Por que no projeto `Api`?** É uma porta de entrada, como um Controller: recebe algo de fora e
  reage. Por enquanto só loga. No passo do Inbox ele passa a chamar um caso de uso.

**Onde:** `src/Api/Program.cs`, logo depois do `builder.Services.AddApplication();`:

```csharp
    // Consumer do RabbitMQ: roda em segundo plano, junto com a API.
    builder.Services.AddHostedService<UserRegisteredConsumer>();
```

E o `using Api.Consumers;` no topo.

---

## Como testar

Com os containers no ar, suba a API (`./scripts/start-api.sh`).

**1. O caminho feliz.**

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"maria.silva","email":"maria@example.com","password":"Senha123"}'
```

`201`, e no log:

```
[INF] Carrinho seria aberto para o usuário 01a2... (evento 01a2...)
```

**2. O caminho no painel.** Abra http://localhost:15672 (usuário e senha `guest`):

- **Exchanges** → `ecommerce.events`, do tipo `topic`. Em **Bindings**, a fila `cart.user-registered`
  com a routing key `users.user-registered`.
- **Queues** → `cart.user-registered`, com 0 mensagens: o consumer leu e deu `ack`.
- **Connections** → `ecommerce-api`.

**3. O buraco: RabbitMQ fora do ar.** Com a API **já rodando**, pare o RabbitMQ e cadastre alguém:

```bash
docker stop ecommerce-rabbitmq
```

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"ana.lima","email":"ana@example.com","password":"Senha123"}'
```

A resposta é **500**. Mas a Ana **foi salva**: o Commit aconteceu antes do `PublishAsync`. Confira:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "select user_name from users.\"AspNetUsers\" where user_name = 'ana.lima'"
```

E o aviso dela se perdeu para sempre: ao religar o RabbitMQ (`docker start ecommerce-rabbitmq`),
nada acontece. O carrinho da Ana nunca vai abrir. Pior: se ela tentar de novo, recebe `409`.

---

## Para pensar

**1. Gravar em dois lugares (→ Outbox).** O cadastro grava no Postgres e no RabbitMQ, e nenhuma
transação cobre os dois. Publicar antes do Commit avisa de usuário que talvez não exista; publicar
depois perde o aviso se o RabbitMQ cair. Não tem ordem certa. A saída é gravar **num lugar só**: o
**Outbox**, próximo passo.

**2. A API não sobe sem o RabbitMQ.** A conexão é criada na subida, com `GetAwaiter().GetResult()`.
Se o RabbitMQ estiver parado nessa hora, a API cai.

**3. O consumer descarta o que falha.** Qualquer erro vira `nack` sem `requeue`. Hoje o consumer só
loga, então quase nada falha. Quando ele fizer algo de verdade, isso vai pesar (passo 05).

---

## Checklist

- [x] Pacote `RabbitMQ.Client` e connection string `rabbitmq` (seção 1).
- [x] `IIntegrationEvent`, `UserRegisteredIntegrationEventV1` e `IEventPublisher` (seção 2).
- [x] `RabbitMqPublisher` e o registro no DI (seção 3).
- [x] Publicar depois do Commit (seção 4).
- [x] `UserRegisteredConsumer` ligado no `Program.cs` (seção 5).
- [x] Testes 1 a 3 de "Como testar".
