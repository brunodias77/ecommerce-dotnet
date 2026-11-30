# Passo 05 — Plano: tentar de novo e Dead Letter Queue

**Spec:** [spec.md](spec.md) (problema, requisitos R1–R5 e critérios de aceite) ·
**Decisões gerais:** [decisions.md](../../../decisions.md)

Leia com calma, digite o código você mesmo (não copie e cole!) e teste. No fim tem um checklist.

---

## Visão geral

```
fila cart.user-registered ──▶ consumer
                                ├─ deu certo ─────────────▶ ack (sai da fila)
                                ├─ falha passageira ──────▶ nack + requeue (volta para a fila, tenta de novo)
                                │                             └─ 5ª entrega? o RabbitMQ desiste ──┐
                                └─ mensagem com defeito ──▶ nack sem requeue ─────────────────────┤
                                                                                                  ▼
                                      exchange ecommerce.dead-letter ──▶ fila cart.user-registered.dead-letter
```

**Termos novos:**

- **Dead Letter Queue (DLQ)**: "fila de cartas mortas". Uma fila comum, só que ninguém consome dela
  automaticamente. Serve para guardar mensagens que não deu para processar.
- **Dead Letter Exchange (DLX)**: a exchange para onde o RabbitMQ manda a mensagem quando ela
  "morre" (levou `nack` sem `requeue`, ou passou do limite de entregas). Configuramos isso **na fila
  principal**, com os *arguments*.
- **Queue arguments**: "regras da casa" que a fila recebe quando é criada (`x-dead-letter-exchange`,
  `x-delivery-limit`...). Uma vez criada, a fila **não aceita** mudar essas regras: tem que apagar e
  criar de novo (veja a seção 2 deste plano).
- **Fila quorum**: um tipo de fila do RabbitMQ (o outro é a *classic*, a que usamos até agora). Ela
  foi feita para ser mais segura e tem um recurso que nos poupa trabalho: **conta sozinha quantas
  vezes entregou cada mensagem** e, com o `x-delivery-limit`, desiste depois de N tentativas.

Testei todo o código abaixo numa cópia do projeto, com um banco temporário e um *virtual host*
separado no RabbitMQ (já apagados). Compila sem avisos e os resultados são exatamente os de "Como
testar". Um detalhe que só apareceu no teste: o `x-delivery-limit` conta as **devoluções**, não as
entregas. Com `x-delivery-limit = 5`, a mensagem era entregue **6** vezes. Por isso o código usa
`MaxDeliveries - 1`.

**Arquivos deste passo:**

| Arquivo | Camada | O que é |
|---------|--------|---------|
| `src/Api/Consumers/UserRegisteredConsumer.cs` | Api | ✏️ Dead letter, novas tentativas e desligamento limpo |

Só um arquivo, e nada de migration: tudo acontece no RabbitMQ.

---

## 1. O consumer (Api)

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

    // Para onde vão as mensagens que não deu para processar: o "setor de devolvidas".
    private const string DeadLetterExchange = "ecommerce.dead-letter";
    private const string DeadLetterQueueName = "cart.user-registered.dead-letter";

    // Quantas vezes o RabbitMQ entrega a mesma mensagem antes de desistir e mandar para a dead letter.
    private const int MaxDeliveries = 5;

    // Espera antes de devolver para a fila. Sem isso, as 5 tentativas acabariam em milissegundos,
    // antes de o banco ter tempo de voltar.
    private static readonly TimeSpan RetryDelay = TimeSpan.FromSeconds(2);

    private IChannel? _channel;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var channel = await connection.CreateChannelAsync(cancellationToken: stoppingToken);
        _channel = channel;

        // 1. A dead letter: uma exchange só para devolvidas, e a fila do Cart ligada nela.
        await channel.ExchangeDeclareAsync(DeadLetterExchange, ExchangeType.Direct, durable: true, cancellationToken: stoppingToken);
        await channel.QueueDeclareAsync(DeadLetterQueueName, durable: true, exclusive: false, autoDelete: false, cancellationToken: stoppingToken);
        await channel.QueueBindAsync(DeadLetterQueueName, DeadLetterExchange, routingKey: QueueName, cancellationToken: stoppingToken);

        // 2. A fila principal, agora com "regras da casa" (os arguments).
        await channel.ExchangeDeclareAsync(RabbitMqPublisher.EventsExchange, ExchangeType.Topic, durable: true, cancellationToken: stoppingToken);
        await channel.QueueDeclareAsync(QueueName, durable: true, exclusive: false, autoDelete: false,
            arguments: new Dictionary<string, object?>
            {
                ["x-queue-type"] = "quorum",                     // fila quorum: ela conta as entregas sozinha
                ["x-delivery-limit"] = MaxDeliveries - 1,        // conta as DEVOLUÇÕES: 4 devoluções = 5 entregas
                ["x-dead-letter-exchange"] = DeadLetterExchange, // passou do limite (ou nack sem requeue): vai para cá...
                ["x-dead-letter-routing-key"] = QueueName        // ...com este endereço, e cai na dead letter do Cart
            },
            cancellationToken: stoppingToken);
        await channel.QueueBindAsync(QueueName, RabbitMqPublisher.EventsExchange, UserRegisteredIntegrationEventV1.RoutingKey, cancellationToken: stoppingToken);

        // No máximo 10 mensagens "na mão" sem confirmar. O resto espera na fila.
        await channel.BasicQosAsync(prefetchSize: 0, prefetchCount: 10, global: false, cancellationToken: stoppingToken);

        var consumer = new AsyncEventingBasicConsumer(channel);
        consumer.ReceivedAsync += async (_, delivery) =>
        {
            // Erro tipo 1: a mensagem em si está estragada. Tentar de novo nunca vai dar certo.
            var message = TryDeserialize(delivery.Body);
            if (message is null)
            {
                logger.LogError("Mensagem com defeito (não é um UserRegistered válido): vai direto para a dead letter");
                // requeue: false numa fila com dead letter = "não volta para a fila, vai para as devolvidas".
                await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: false);
                return;
            }

            try
            {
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

                // ack = "recebi e processei, pode apagar da fila". Repetida também leva ack.
                await channel.BasicAckAsync(delivery.DeliveryTag, multiple: false);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                // A API está desligando no meio do processamento. Não dá ack nem nack: quando o canal
                // fechar, o RabbitMQ devolve sozinho para a fila tudo o que ficou sem ack.
                logger.LogInformation("API desligando: evento {EventId} volta para a fila", message.EventId);
            }
            catch (Exception exception)
            {
                // Erro tipo 2: falha passageira (o banco caiu, um timeout). Pode dar certo daqui a pouco.
                logger.LogWarning(exception, "Falha ao processar o evento {EventId} (entrega {Delivery} de {Max})",
                    message.EventId, DeliveryNumber(delivery), MaxDeliveries);

                await Task.Delay(RetryDelay); // respira antes de tentar de novo
                // requeue: true = volta para a fila. Na 5ª entrega, o RabbitMQ manda para a dead letter.
                // Com o Inbox, reprocessar é seguro: se o efeito já tivesse entrado, viraria "repetida".
                await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: true);
            }
        };

        // autoAck: false = a mensagem só sai da fila quando a gente der o ack lá em cima.
        await channel.BasicConsumeAsync(QueueName, autoAck: false, consumer: consumer, cancellationToken: stoppingToken);
    }

    // Devolve null se o corpo não for um UserRegistered de verdade (texto solto, JSON sem os ids...).
    private static UserRegisteredIntegrationEventV1? TryDeserialize(ReadOnlyMemory<byte> body)
    {
        try
        {
            var message = JsonSerializer.Deserialize<UserRegisteredIntegrationEventV1>(body.Span, JsonSerializerOptions.Web);
            return message is null || message.EventId == Guid.Empty || message.UserId == Guid.Empty ? null : message;
        }
        catch (JsonException) // não é JSON, ou um campo veio com o tipo errado
        {
            return null;
        }
    }

    // A fila quorum anota no cabeçalho "x-delivery-count" quantas vezes a mensagem já voltou.
    // Na primeira entrega o cabeçalho nem existe: é a entrega 1. Serve só para o log.
    private static long DeliveryNumber(BasicDeliverEventArgs delivery) =>
        delivery.BasicProperties.Headers?.TryGetValue("x-delivery-count", out var count) == true
            ? Convert.ToInt64(count) + 1
            : 1;

    public override void Dispose()
    {
        _channel?.Dispose(); // fecha o canal quando a API desliga
        base.Dispose();
    }
}
```

O que mudou, parte por parte:

- **A dead letter é só uma fila comum** (`cart.user-registered.dead-letter`) ligada numa exchange
  só para devolvidas (`ecommerce.dead-letter`). Ninguém consome dela: as mensagens ficam lá
  paradas, esperando alguém olhar.
- **Os 4 arguments da fila principal** fazem o trabalho pesado, e quem cumpre é o **próprio
  RabbitMQ**, não o nosso código:
  - `x-queue-type = quorum`: troca o tipo da fila para quorum, a que sabe contar entregas.
  - `x-delivery-limit`: depois de 4 devoluções (5 entregas), o RabbitMQ desiste da mensagem.
  - `x-dead-letter-exchange`: quando a mensagem "morre", ela vai para essa exchange em vez de sumir.
  - `x-dead-letter-routing-key`: o endereço que ela leva até lá. Usamos o nome da fila do Cart. Assim,
    no futuro, cada módulo tem a sua dead letter, mesmo todos usando a mesma exchange.
- **Por que a exchange da dead letter é `Direct`, e não `Topic`?** `Direct` entrega pelo endereço
  exato, sem curingas (`*`, `#`). Para "a devolvida do Cart vai para a fila do Cart", basta.
- **O `TryDeserialize` separa o erro tipo 1.** Se o corpo não é um `UserRegistered` de verdade, vai
  direto para a dead letter. Não adianta tentar 5 vezes um JSON quebrado. Os `Guid.Empty` pegam o
  caso de um JSON válido, mas sem os campos (`{}` vira um evento com ids zerados).
- **O `catch (OperationCanceledException) when (...)` vem antes do `catch (Exception)`.** O C#
  testa os `catch` de cima para baixo, e o primeiro que servir ganha. O `when` é um filtro: só pega
  o cancelamento quando **é a API desligando** (e não um timeout qualquer, que também lança
  `OperationCanceledException`). Nesse caso a gente **não faz nada**: a mensagem sem `ack` volta
  para a fila sozinha quando o canal fecha.
- **O `Task.Delay(RetryDelay)` antes do `nack`.** Sem ele, o RabbitMQ devolveria e entregaria de
  novo na hora: as 5 tentativas aconteceriam em poucos milissegundos, e o banco não teria tempo de
  voltar. Com 2 segundos entre elas, a mensagem aguenta uns 10 segundos de banco fora do ar.
  - **Atenção:** enquanto espera, o consumer fica parado (ele processa uma mensagem por vez). Para
    estudo é aceitável. O jeito "profissional" é uma *fila de espera* com tempo de vida (TTL), que
    devolve a mensagem sozinha depois de X segundos, sem travar ninguém. Fica no "Para pensar".
- **O `DeliveryNumber`** só deixa o log mais claro ("entrega 3 de 5"). Quem conta as entregas é o
  RabbitMQ, no cabeçalho `x-delivery-count`.

---

## 2. Apagar a fila antiga (uma vez só)

A fila `cart.user-registered` já existe no seu RabbitMQ, do tipo *classic* e sem arguments. O
RabbitMQ **não deixa** mudar as regras de uma fila que já existe. Se você só trocar o código e subir
a API, o `QueueDeclareAsync` falha com algo assim:

```
PRECONDITION_FAILED - inequivalent arg 'x-queue-type' for queue 'cart.user-registered'
```

E, como o consumer é um `BackgroundService`, esse erro **derruba a API inteira**.

Então, **com a API parada**, apague a fila antiga:

```bash
docker exec ecommerce-rabbitmq rabbitmqctl delete_queue cart.user-registered
```

Na próxima subida, o consumer cria a fila de novo, agora do tipo quorum e com a dead letter.

> Apagar a fila apaga as mensagens que estiverem nela. Aqui não tem problema: é ambiente de
> estudo, e a fila deve estar vazia (confira a coluna *Messages* no painel antes, se quiser). Em
> produção, a troca de tipo de fila é uma migração planejada.

---

## Como testar

Suba a API (`./scripts/start-api.sh`) e abra o painel do RabbitMQ em http://localhost:15672
(usuário e senha `guest`), aba **Queues and Streams**. Devem aparecer as duas filas:

| Name | Type |
|------|------|
| `cart.user-registered` | quorum |
| `cart.user-registered.dead-letter` | classic |

Clique na `cart.user-registered` e abra **Features**/**Arguments**: lá estão os 4 arguments do código.

Nos testes 2 a 4, você publica mensagens à mão pelo painel: aba **Exchanges** → `ecommerce.events` →
**Publish message**, com *Routing key* `users.user-registered` e, em *Properties*,
`content_type` = `application/json`.

**1. Nada mudou no caminho feliz.** Cadastre alguém novo:

```bash
curl -i -X POST http://localhost:5247/api/v1/auth/register -H "Content-Type: application/json" -d '{"username":"diego.lima","email":"diego@example.com","password":"Senha123"}'
```

`201`, e no log a mesma linha de sempre:

```
[11:19:05 INF] Carrinho seria aberto para o usuário 01a22cd2-ce54-... (evento 01a22cd2-d005-...)
```

**2. Mensagem com defeito.** Publique pelo painel com o *Payload* `isso nao e json`. No log:

```
[11:19:07 ERR] Mensagem com defeito (não é um UserRegistered válido): vai direto para a dead letter
```

Uma linha só, sem nenhuma tentativa: foi direto. Em **Queues**, a `cart.user-registered.dead-letter`
passa a ter **1** mensagem. (O painel atualiza os números a cada 5 segundos: se ainda mostrar 0,
espere um pouco.)

**3. Falha passageira que se resolve.** Vamos "tirar o banco do ar" só para o Inbox, renomeando a
tabela. O consumer vai falhar, porque a tabela `shared.inbox_messages` deixa de existir:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "alter table shared.inbox_messages rename to inbox_off"
```

Publique pelo painel este *Payload* (ids inventados):

```json
{"eventId":"01a2f000-0000-7000-8000-000000000001","userId":"01a2f000-0000-7000-8000-000000000002","occurredOn":"2026-11-30T10:00:00Z"}
```

Espere umas 2 ou 3 linhas de falha no log e "devolva o banco":

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "alter table shared.inbox_off rename to inbox_messages"
```

No meu teste:

```
[11:19:11 WRN] Falha ao processar o evento 01a2f000-...-000000000001 (entrega 1 de 5)
[11:19:14 WRN] Falha ao processar o evento 01a2f000-...-000000000001 (entrega 2 de 5)
[11:19:19 WRN] Falha ao processar o evento 01a2f000-...-000000000001 (entrega 3 de 5)
[11:19:21 INF] Carrinho seria aberto para o usuário 01a2f000-...-000000000002 (evento 01a2f000-...-000000000001)
```

Antes deste passo, essa mensagem teria sido jogada fora na primeira falha.

**4. Falha que não se resolve.** Renomeie a tabela de novo (o mesmo `rename to inbox_off`) e publique
outro evento (troque o final do `eventId` para `...0003` e do `userId` para `...0004`). Desta vez,
**não** devolva a tabela. Depois de uns 10 segundos:

```
[11:21:44 WRN] Falha ao processar o evento 01a2f000-...-000000000003 (entrega 1 de 5)
[11:21:46 WRN] Falha ao processar o evento 01a2f000-...-000000000003 (entrega 2 de 5)
[11:21:48 WRN] Falha ao processar o evento 01a2f000-...-000000000003 (entrega 3 de 5)
[11:21:51 WRN] Falha ao processar o evento 01a2f000-...-000000000003 (entrega 4 de 5)
[11:21:53 WRN] Falha ao processar o evento 01a2f000-...-000000000003 (entrega 5 de 5)
```

Exatamente 5, e para. A dead letter agora tem **2** mensagens (a do teste 2 e esta). Para ver o
conteúdo: **Queues** → `cart.user-registered.dead-letter` → **Get messages**. Repare no cabeçalho
`x-death`: o RabbitMQ anota de que fila a mensagem veio e por quê (`delivery_limit` ou `rejected`).

**Não esqueça de devolver a tabela** antes de seguir:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "alter table shared.inbox_off rename to inbox_messages"
```

**5. (Opcional) Reprocessar uma mensagem da dead letter.** Com o banco de volta, a mensagem do
teste 4 já pode ser processada. No **Get messages** da dead letter, escolha *Ack mode* =
`Automatic ack` (tira da fila), copie o *Payload* e publique de novo em `ecommerce.events`, como nos
outros testes. O log mostra `Carrinho seria aberto`. Se publicar duas vezes, a segunda vira
`Mensagem repetida ignorada`: o Inbox continua cuidando disso.

**6. (Opcional) Desligar a API no meio.** É difícil de pegar na mão, porque o processamento leva
milissegundos. No meu teste, travei a tabela do Inbox com um `LOCK TABLE` (assim o caso de uso fica
esperando) e desliguei a API nesse meio-tempo. O log mostrou:

```
[11:22:19 INF] Application is shutting down...
[11:22:19 INF] API desligando: evento 01a2f000-...-000000000007 volta para a fila
```

E a mensagem continuou na `cart.user-registered`, pronta para quando a API voltar. Antes deste
passo, ela teria sido descartada.

---

## Para pensar

**1. O consumer fica parado durante o `Task.Delay`.** Enquanto uma mensagem espera os 2 segundos,
as outras da fila esperam junto. O jeito sem esse problema é uma **fila de espera** (*retry queue*):
em vez de esperar no código, o consumer manda a mensagem para uma fila com `x-message-ttl` = 2000
(tempo de vida de 2 s) **e sem consumidor**. Quando o tempo acaba, ela "morre", e a dead letter
**dessa** fila aponta de volta para a fila principal. O RabbitMQ faz a espera, e o consumer segue
livre. Com várias filas de espera (2 s, 10 s, 1 min), sai o famoso *backoff exponencial*.

**2. A API não sobe sem o RabbitMQ.** A conexão é criada com `GetAwaiter().GetResult()` assim que o
consumer ou o `OutboxProcessor` pedem por ela. Se o RabbitMQ estiver desligado, a API cai na subida.
Teste: `docker stop ecommerce-rabbitmq` e suba a API. Isso contraria a ideia do Outbox ("o
cadastro funciona mesmo com o RabbitMQ fora"). O conserto é criar a conexão com novas tentativas,
sem travar a subida. É um bom aquecimento para o **Circuit Breaker**.

**3. Quem olha a dead letter?** Uma mensagem parada lá é um usuário sem carrinho. Num sistema de
verdade, um alerta avisa quando a dead letter tem mensagens (a TASK-001 pede isso em
"Observabilidade"). Por enquanto, quem olha é você, pelo painel.

**4. Próximo item do mapa: Concorrência.** Com duas instâncias da API, os dois `OutboxProcessor`
pegam as mesmas mensagens `PENDING` e enviam tudo em dobro. O Inbox absorve a duplicata, mas o
trabalho é feito duas vezes. Resolver isso (com `FOR UPDATE SKIP LOCKED`) abre o passo de
**Concorrência**.

---

## Checklist

- [ ] Digitar o novo `src/Api/Consumers/UserRegisteredConsumer.cs` (seção 1).
- [ ] `dotnet build` sem avisos.
- [ ] Parar a API e apagar a fila antiga (seção 2).
- [ ] Subir a API e conferir as duas filas no painel.
- [ ] Testes 1 a 4 de "Como testar" (critérios de aceite R1, R2, R3, R5).
- [ ] (Opcional) Testes 5 e 6 (reprocessar da dead letter, R4).
- [ ] Devolver a tabela `shared.inbox_messages` se ela ainda estiver renomeada.
- [ ] Marcar o passo como ✅ na [spec da feature](../spec.md) e adicionar uma linha no [roadmap](../../../roadmap.md#histórico).
