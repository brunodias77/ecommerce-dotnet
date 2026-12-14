# Passo 07 — Plano: esvaziar a caixa de saída mais rápido

**Spec:** [spec.md](spec.md) (problema, requisitos R1–R7 e critérios de aceite) ·
**Decisões gerais:** [decisions.md](../../../decisions.md)

Leia com calma, digite o código você mesmo (não copie e cole!) e teste. No fim tem um checklist.

> **Este passo é feito em duas partes, medindo entre elas.** Primeiro você mede a versão de hoje,
> depois digita a parte 1 (R1) e mede, depois a parte 2 (R2) e mede de novo. A lição mais importante
> do passo é essa: **meça antes de paralelizar**. Às vezes o que deixa tudo lento nem é o que parece.

---

## Visão geral

**As três medições do meu teste** (uma instância, 1.000 eventos `PENDING`, tempo até não sobrar nenhum):

| Versão | Tempo | O que mudou |
|--------|-------|-------------|
| Hoje | **99,6 s** | 20 mensagens, uma de cada vez, e 2 segundos dormindo |
| Parte 1 (R1) | **26,8 s – 28,6 s** | para de dormir quando ainda tem trabalho |
| Parte 2 (R1 + R2) | **6,1 s – 6,4 s** | envia até 10 mensagens ao mesmo tempo |

Do começo ao fim, **uns 16 vezes mais rápido**. Repare que a parte 1 nem é paralelismo: só tirou o
cochilo. Ela sozinha ganhou quase 4 vezes. O paralelismo ganhou mais 4 vezes em cima disso.

**Onde está o tempo de cada envio?** Na parte 1, cada mensagem leva uns 27 ms. Quase tudo é
**espera de rede**: abrir um canal, declarar a exchange, publicar, esperar o RabbitMQ confirmar,
fechar o canal. São várias idas e voltas, e o worker fica parado em cada uma. Paralelismo funciona
muito bem para esse tipo de espera: enquanto um envio espera a resposta, outros 9 estão andando.

```
uma de cada vez:   [envio 1 ··espera··][envio 2 ··espera··][envio 3 ··espera··] ...

10 ao mesmo tempo: [envio 1 ··espera··][envio 11 ··espera··]
                   [envio 2 ··espera··][envio 12 ··espera··]
                   ...                  ...
                   [envio 10 ··espera··][envio 20 ··espera··]
```

É o supermercado abrindo 10 caixas em vez de 1. Mas com um cuidado: só tem **um** livro-caixa (o
`DbContext`). Os 10 caixas atendem ao mesmo tempo e anotam cada venda num papelzinho com o número
do cliente. No fim, **uma pessoa só** passa os papeizinhos para o livro.

**Termos novos:**

- **`Parallel.ForAsync`**: um `for` do próprio .NET que roda as voltas **ao mesmo tempo**, com um
  limite de quantas de cada vez. Existe desde o .NET 8, e não precisa de pacote nenhum.
- **`MaxDegreeOfParallelism`**: esse limite (o "grau de paralelismo"). Aqui, 10.
- **Thread-safe** (explicado na spec): o `DbContext` **não** é. Se duas tarefas usarem o mesmo
  `DbContext` ao mesmo tempo, o EF Core lança `InvalidOperationException` ("A second operation was
  started on this context..."), ou pior, embaralha os dados sem avisar.

**Arquivos deste passo:**

| Arquivo | Camada | O que é |
|---------|--------|---------|
| [src/Infrastructure/Outbox/OutboxProcessor.cs](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs) | Infrastructure | ✏️ Parte 1: o laço do R1. Parte 2: envio em paralelo |

Nenhum pacote, nenhuma migration.

Testei todo o código abaixo numa cópia do projeto, com um banco temporário e um *virtual host*
separado no RabbitMQ (já apagados). Compila sem avisos e os resultados são os de "Como testar".

---

## 0. Medir a versão de hoje

Antes de digitar qualquer coisa. Suba a API ([`./scripts/start-api.sh`](../../../../scripts/start-api.sh)) e, num segundo terminal, crie
**1.000 eventos `PENDING`** de uma vez (o mesmo `insert` do passo 06, com `1000`):

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "insert into shared.outbox_messages (id, event_type, payload, occurred_on, status, attempt_count) select id, 'users.user-registered', json_build_object('eventId', id, 'userId', gen_random_uuid(), 'occurredOn', now())::text, now() + n * interval '1 millisecond', 'PENDING', 0 from (select gen_random_uuid() as id, n from generate_series(1, 1000) as n) as s"
```

E, **logo em seguida**, este cronômetro. Ele pergunta ao banco, a cada 0,2 s, quantas faltam, e para
quando chega a zero. O `time` mostra quanto demorou (a linha `real`, ou `total` no zsh):

```bash
time (while [ "$(docker exec ecommerce-postgres psql -U postgres -d ecommerce -tAc "select count(*) from shared.outbox_messages where status = 'PENDING'")" != "0" ]; do sleep 0.2; done)
```

No meu teste: **99,6 s**. A conta da spec (10 por segundo) bate certinho. Anote o seu número: as
máquinas são diferentes, o que importa é a comparação entre as três versões.

---

## 1. Parte 1 (R1): não dormir com trabalho na mesa

**Onde:** [src/Infrastructure/Outbox/OutboxProcessor.cs](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs). São quatro mudanças pequenas.

> Os links com número de linha abaixo apontam para o arquivo **como ele está antes** da parte 1.
> Faça as mudanças de baixo para cima (1.4, 1.3, 1.2, 1.1) e as linhas continuam batendo.

**1.1.** No `ExecuteAsync`, troque a linha `await PublishPendingAsync(stoppingToken);` ([linha 27](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs#L27)) por:

```csharp
                    // R1: enquanto o lote vier cheio e sem falha, ainda tem trabalho na mesa:
                    // busca o próximo na hora. Lote incompleto, vazio ou com falha: volta a esperar o timer.
                    while (await PublishPendingAsync(stoppingToken))
                    {
                    }
```

**1.2.** O método passa a responder "tem mais trabalho?". Troque a assinatura ([linha 43](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs#L43)):

```csharp
    private async Task<bool> PublishPendingAsync(CancellationToken cancellationToken)
```

**1.3.** Logo antes do `foreach` ([linha 67](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs#L67)), crie a variável que lembra se alguma mensagem falhou, e marque
`false` no `catch`, antes do `break` ([linha 79](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs#L79)):

```csharp
        var allSent = true;
        foreach (var message in messages)
        {
```

```csharp
                allSent = false;
                break; // o RabbitMQ provavelmente está fora: nem tenta as próximas, espera a próxima rodada
```

**1.4.** No fim do método, depois do `CommitAsync` ([linha 85](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs#L85)):

```csharp
        return messages.Count == BatchSize && allSent;
```

O que isso faz:

- **`while (await PublishPendingAsync(...)) { }`** é um laço sem corpo: todo o trabalho está na
  condição. Ele repete enquanto o método responder `true`.
- **Por que "lote cheio" quer dizer "tem mais"?** Se o banco devolveu 20 linhas, e 20 é o limite,
  provavelmente sobraram outras. Se devolveu 5, não sobrou nada: a próxima rodada pode esperar.
  (Pode ser que eram exatamente 20. Aí a volta seguinte vem vazia e o laço para. Custa uma consulta.)
- **Por que não continuar quando algo falhou?** Se o RabbitMQ caiu, buscar o próximo lote na hora
  seria martelar um serviço fora do ar sem parar. Com falha, o worker volta ao ritmo de 2 segundos.
- **Cada volta é uma transação nova** (o método todo roda de novo), então as travas do passo 06 são
  soltas a cada lote. A outra instância continua conseguindo pegar a sua parte.

Compile, suba a API e meça de novo (seção 0). No meu teste: **26,8 s a 28,6 s**.

---

## 2. Parte 2 (R2): várias mensagens ao mesmo tempo

**Onde:** [src/Infrastructure/Outbox/OutboxProcessor.cs](../../../../src/Infrastructure/Outbox/OutboxProcessor.cs) (substitui o arquivo inteiro; já inclui a parte 1).

```csharp
using Infrastructure.Messaging;
using Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Infrastructure.Outbox;

// O "carteiro" do Outbox: pega as mensagens pendentes e envia para o RabbitMQ, várias ao mesmo tempo.
// Com a caixa cheia, emenda um lote no outro; com a caixa vazia, confere de novo a cada 2 segundos.
// Se o RabbitMQ estiver fora do ar, a mensagem continua PENDING e é tentada de novo na próxima rodada.
public sealed class OutboxProcessor(IServiceScopeFactory scopeFactory, RabbitMqPublisher publisher, TimeProvider clock, ILogger<OutboxProcessor> logger) : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(2);
    private const int BatchSize = 20;        // no máximo 20 mensagens por lote
    private const int MaxParallelSends = 10; // no máximo 10 envios ao mesmo tempo (os "caixas abertos")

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
                    // R1: enquanto o lote vier cheio e sem falha, ainda tem trabalho na mesa:
                    // busca o próximo na hora. Lote incompleto, vazio ou com falha: volta a esperar o timer.
                    while (await PublishPendingAsync(stoppingToken))
                    {
                    }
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

    // Envia um lote. Devolve true quando vale a pena buscar o próximo na hora (lote cheio e sem falhas).
    private async Task<bool> PublishPendingAsync(CancellationToken cancellationToken)
    {
        // O BackgroundService vive a aplicação inteira, mas o ApplicationDbContext é "um por requisição"
        // (Scoped). Por isso criamos um escopo novo a cada lote, como se fosse uma requisição.
        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();

        // 1. Uma transação por lote. As travas do FOR UPDATE duram até o Commit (ou até a conexão
        //    cair): se esta instância morrer no meio, o Postgres solta as linhas sozinho.
        await using var transaction = await db.Database.BeginTransactionAsync(cancellationToken);

        // 2. "Me dá até 20 pendentes, as mais antigas primeiro, e trava para mim."
        //    FOR UPDATE  = trava as linhas lidas até o fim da transação.
        //    SKIP LOCKED = pula as linhas que outra instância já travou, em vez de ficar esperando.
        var messages = await db.OutboxMessages
            .FromSql($"""
                SELECT * FROM shared.outbox_messages
                WHERE status = 'PENDING'
                ORDER BY occurred_on
                LIMIT {BatchSize}
                FOR UPDATE SKIP LOCKED
                """)
            .ToListAsync(cancellationToken);

        // 3. Envia em paralelo, no máximo MaxParallelSends ao mesmo tempo. Cada tarefa só fala com o
        //    RabbitMQ (cada envio abre o seu próprio canal) e anota o resultado na SUA posição do array.
        //    Ninguém toca no DbContext aqui dentro: ele não aguenta duas tarefas ao mesmo tempo.
        var results = new (DateTimeOffset? PublishedOn, string? Error)[messages.Count];
        var options = new ParallelOptions { MaxDegreeOfParallelism = MaxParallelSends, CancellationToken = cancellationToken };

        await Parallel.ForAsync(0, messages.Count, options, async (i, token) =>
        {
            var message = messages[i];
            try
            {
                await publisher.PublishAsync(message.EventType, message.Id, message.Payload, token);
                results[i] = (clock.GetUtcNow(), null);
                logger.LogInformation("Outbox: evento {EventType} {EventId} enviado", message.EventType, message.Id);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                // Falhou só esta. As outras seguem o seu caminho (sem o "break" de antes).
                results[i] = (null, exception.Message);
            }
        });

        // 4. De volta a uma tarefa só: agora sim, passa os resultados para as entidades (DbContext).
        var allSent = true;
        for (var i = 0; i < messages.Count; i++)
        {
            var (publishedOn, error) = results[i];
            if (publishedOn is not null)
            {
                messages[i].MarkPublished(publishedOn.Value);
            }
            else
            {
                allSent = false;
                messages[i].MarkAttemptFailed(error!);
                logger.LogWarning("Outbox: falha ao enviar {EventId} (tentativa {Attempt}): {Error}", messages[i].Id, messages[i].AttemptCount, error);
            }
        }

        // 5. Grava os status (PUBLISHED, ou as tentativas que falharam) e solta as travas, tudo de uma vez.
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);

        return messages.Count == BatchSize && allSent;
    }
}
```

O que mudou na parte 2, bloco por bloco:

- **`MaxParallelSends = 10`**: o grau de paralelismo. Por que não 20 (o lote inteiro)? Porque cada
  envio abre um canal no RabbitMQ, e um limite protege quem recebe. Com 10, o ganho já foi grande no meu teste.
  Experimente outros números e meça (mas lembre que ajustar números está fora do escopo).
- **O array `results` é o "papelzinho" de cada caixa.** Cada tarefa escreve **só na sua posição**
  (`results[i]`). Duas tarefas nunca escrevem no mesmo lugar, então não precisa de trava. Se todas
  escrevessem numa `List<T>` com `Add`, aí sim teria problema: `List<T>` não é thread-safe.
- **`(DateTimeOffset? PublishedOn, string? Error)`** é uma **tupla**: um "pacotinho" de dois valores
  sem precisar criar uma classe. Enviou: tem a data, sem erro. Falhou: sem data, com a mensagem de erro.
- **Dentro do `Parallel.ForAsync`, ninguém toca no `DbContext`** (R4). O `publisher` pode ser usado
  por várias tarefas ao mesmo tempo, porque cada `PublishAsync` abre o **seu próprio canal**
  (lembra do comentário "um canal não deve ser usado por duas threads ao mesmo tempo", lá no
  [`RabbitMqPublisher`](../../../../src/Infrastructure/Messaging/RabbitMqPublisher.cs)?). O `logger` também aguenta.
- **O `for` do bloco 4 roda numa tarefa só**, depois que **todas** as tarefas terminaram. É ele que
  chama `MarkPublished`/`MarkAttemptFailed` nas entidades, e o `SaveChangesAsync` grava.
- **Sem `break` no erro** (R3). Uma falha não para as outras: as que deram certo viram `PUBLISHED`.
  O lado ruim: com o RabbitMQ fora, as 20 do lote falham **juntas** (20 avisos no log por rodada, em
  vez de 1). Veja "Para pensar".
- **A ordem dentro do lote deixa de ser garantida** (R7): o evento 5 pode terminar antes do 3.
- **Desligar no meio (R6).** O `token` cancela os envios em andamento, o `Parallel.ForAsync` lança
  `OperationCanceledException` e o método sai **sem** chegar ao `SaveChangesAsync`. A transação é
  desfeita: nenhuma linha vira `PUBLISHED`. As que já tinham saído são reenviadas na próxima subida, e
  o Inbox ignora as repetidas.

Compile, suba a API e meça de novo (seção 0). No meu teste: **6,1 s a 6,4 s**, com uns 200 envios
por segundo, sem pausa entre os lotes.

---

## Como testar

Crie os eventos com o `insert` da seção 0, trocando o `1000` quando indicado.

**1. As três medições.** Seção 0 (versão de hoje), fim da seção 1 (parte 1) e fim da seção 2
(parte 2). A parte 2 tem que ser mais rápida que a parte 1 (R2). No meu teste: 99,6 s → 27 s → 6 s.

**2. Lotes emendados e a espera de volta (R1).** Com a parte 2, crie **25** eventos. No log, os 25
`Outbox: evento ... enviado` saem no **mesmo segundo**: um lote cheio de 20, e na hora o lote de 5.
Como o lote de 5 não veio cheio, o worker volta a esperar. Crie mais **1** evento: ele sai na
próxima batida do despertador (até 2 segundos depois). No meu teste:

```
11:32:58  25 envios     ← 20 + 5, emendados
11:33:02   1 envio      ← o evento avulso, na batida seguinte do timer
```

**3. RabbitMQ fora do ar (R3).** `docker stop ecommerce-rabbitmq`, crie **30** eventos e espere uns
segundos. Contagem por status:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "select status, count(*), min(attempt_count), max(attempt_count) from shared.outbox_messages where status = 'PENDING' group by status"
```

Nenhuma vira `PUBLISHED`. As **20 mais antigas** acumulam tentativas (o lote falha inteiro, então o
worker não busca as outras 10 na hora e volta a esperar os 2 segundos). As outras 10 esperam a vez,
com `attempt_count` 0. No log, 20 avisos `falha ao enviar` por rodada. Religue
(`docker start ecommerce-rabbitmq`): as 30 saem, sem repetida.

> Com o RabbitMQ parado, **não reinicie** a API: ela não sobe sem ele (problema conhecido).

**4. Duas instâncias (R5).** Como no passo 06: terminal 1 com `./scripts/start-api.sh | tee api-5247.log`,
terminal 2 com a segunda instância na porta 5248 (`--no-build`) e `| tee api-5248.log`. Crie os
**1.000** eventos e conte:

```bash
grep -c "Outbox: evento" api-5247.log api-5248.log
```

```bash
grep -c "Mensagem repetida" api-5247.log api-5248.log
```

No meu teste: **500 + 500** envios e **zero** repetidas. O paralelismo dentro de cada instância não
atrapalhou as travas entre elas.

**5. (Opcional) Desligar no meio (R6).** Com uma instância, crie 1.000 eventos e, uns 3 segundos
depois, Ctrl+C na API. No meu teste, ficaram 420 `PUBLISHED` e 580 `PENDING`. Suba de novo, espere
esvaziar e rode:

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "select count(*) from shared.outbox_messages o where status = 'PUBLISHED' and not exists (select 1 from shared.inbox_messages i where i.message_id = o.id::text)"
```

Tem que dar **0**: nenhuma mensagem foi marcada `PUBLISHED` sem chegar de verdade ao consumer. No
meu teste, a segunda subida mostrou **20** `Mensagem repetida ignorada`: era o lote que estava no meio
na hora do Ctrl+C. Ele já tinha saído, mas a transação foi desfeita, então foi enviado de novo. O
Inbox segurou.

**6. Nada mais mudou.** Um cadastro novo pelo `curl` continua dando `201` e `Carrinho seria aberto`.

---

## Para pensar

**1. Medir primeiro.** Se você tivesse começado pelo paralelismo sem a parte 1, o ganho seria pequeno:
o worker continuaria dormindo 2 segundos a cada 20 mensagens, e o teto continuaria perto de 10 por
segundo. O gargalo de verdade era o cochilo. **Paralelizar o que não é o gargalo não adianta.**

**2. Mais caixas nem sempre é melhor.** Teste `MaxParallelSends` com 1, 5, 10 e 20. Em algum ponto o
ganho para de crescer, porque o gargalo muda de lugar (o RabbitMQ, a rede, o próprio consumer
disputando a mesma máquina). Paralelismo tem limite, e o limite é sempre o recurso mais lento.

**3. 20 falhas por rodada com o RabbitMQ fora.** Antes, o `break` parava no primeiro erro. Agora o lote
inteiro tenta e falha. É mais barulho no log e mais pancada num serviço que já está caído. A saída
certa é **parar de tentar por um tempo** quando muitos envios seguidos falham: o **Circuit Breaker**,
próximo item do mapa.

**4. Abrir um canal por mensagem.** Cada envio abre e fecha um canal no RabbitMQ: são várias idas e
voltas só de "cerimônia". Dava para reaproveitar canais (um por tarefa paralela, por exemplo), mas aí
volta a regra "um canal, uma tarefa de cada vez". Fica de desafio: quanto isso ganharia?

---

## Checklist

- [ ] Seção 0: medir a versão de hoje com 1.000 eventos.
- [ ] Seção 1: digitar a parte 1 (R1), compilar e medir.
- [ ] Seção 2: digitar a parte 2 (R2), compilar sem avisos e medir.
- [ ] Teste 2: lotes emendados e a espera de volta (R1).
- [ ] Teste 3: RabbitMQ fora do ar (R3).
- [ ] Teste 4: duas instâncias, 1.000 envios e nenhuma repetida (R5).
- [ ] (Opcional) Teste 5: desligar no meio (R6).
- [ ] Teste 6: cadastro continua funcionando.
- [ ] Marcar o passo como ✅ na [spec da feature](../spec.md) e adicionar uma linha no [roadmap](../../../roadmap.md#histórico).
