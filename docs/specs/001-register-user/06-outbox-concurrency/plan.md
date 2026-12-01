# Passo 06 — Plano: dois carteiros, nenhuma carta em dobro

**Spec:** [spec.md](spec.md) (problema, requisitos R1–R6 e critérios de aceite) ·
**Decisões gerais:** [decisions.md](../../../decisions.md)

Leia com calma, digite o código você mesmo (não copie e cole!) e teste. No fim tem um checklist.

> **Dica:** faça o teste 1 de "Como testar" **antes** de digitar o código. Ver o problema acontecendo
> na sua máquina ajuda muito a entender a solução.

---

## Visão geral

A ideia é que cada worker **trave** as linhas que pegou, e que os outros **pulem** as linhas travadas
em vez de esperar por elas. Quem faz isso é o próprio Postgres, com duas palavrinhas no fim do
`SELECT`: `FOR UPDATE SKIP LOCKED`.

```
                 shared.outbox_messages (PENDING, da mais antiga para a mais nova)
                 ┌────────────────────┬────────────────────┬──────────────┐
                 │   linhas 1 a 20    │   linhas 21 a 40   │  41 em diante │
                 └────────────────────┴────────────────────┴──────────────┘
                     ▲ travadas pela        ▲ a instância B pula
                     │ instância A          │ as travadas e pega
                     │                      │ as próximas livres
   instância A ──────┘                      └────── instância B
   (envia, marca PUBLISHED, Commit = solta)        (envia, marca PUBLISHED, Commit = solta)
```

Voltando aos dois carteiros: agora, quem pega uma pilha de cartas coloca um **cadeado** nela. O
segundo carteiro vê o cadeado e pega a próxima pilha, sem ficar parado esperando. Se o primeiro
carteiro passar mal e for embora, o cadeado **se abre sozinho**, e a pilha volta para o balcão.

**Termos novos:**

- **`FOR UPDATE`**: "estou lendo estas linhas porque vou alterá-las". O Postgres trava as linhas lidas
  até o fim da **transação**. Outra transação que tentar travar a mesma linha fica esperando.
- **`SKIP LOCKED`**: em vez de esperar, **pula** as linhas que já estão travadas por outra transação e
  devolve as próximas livres. É o que faz dois workers dividirem o trabalho em vez de fazerem fila.
- **Transação aberta**: as travas só existem enquanto a transação está aberta. Elas somem no `Commit`,
  no `Rollback` ou quando a **conexão cai**. É isso que resolve o R3 (o worker que morre) sem nenhuma
  linha de código a mais.

**Arquivos deste passo:**

| Arquivo | Camada | O que é |
|---------|--------|---------|
| `src/Infrastructure/Outbox/OutboxProcessor.cs` | Infrastructure | ✏️ Só o método `PublishPendingAsync` |

Só um método muda, e **sem migration**: não precisa de coluna nova (veja "Por que não usar as colunas
`claim_id` e `claimed_on`?" em "Para pensar").

Testei todo o código abaixo numa cópia do projeto, com um banco temporário e um *virtual host*
separado no RabbitMQ (já apagados), rodando **duas instâncias** da API ao mesmo tempo. Compila sem
avisos e os resultados são os de "Como testar".

---

## 1. O worker trava o que pegou (Infrastructure)

**Onde:** `src/Infrastructure/Outbox/OutboxProcessor.cs`. Substitua **só o método**
`PublishPendingAsync` (o resto da classe continua igual):

```csharp
    private async Task PublishPendingAsync(CancellationToken cancellationToken)
    {
        // O BackgroundService vive a aplicação inteira, mas o ApplicationDbContext é "um por requisição"
        // (Scoped). Por isso criamos um escopo novo a cada rodada, como se fosse uma requisição.
        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();

        // 1. Uma transação por rodada. As travas do FOR UPDATE duram até o Commit (ou até a conexão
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
                logger.LogWarning("Outbox: falha ao enviar {EventId} (tentativa {Attempt}): {Error}", message.Id, message.AttemptCount, exception.Message);
                break; // o RabbitMQ provavelmente está fora: nem tenta as próximas, espera a próxima rodada
            }
        }

        // 3. Grava os status (PUBLISHED, ou a tentativa que falhou) e solta as travas, tudo de uma vez.
        await db.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }
```

O que mudou, parte por parte:

- **A transação (`BeginTransactionAsync`) envolve a rodada inteira.** Sem ela, cada comando seria uma
  transação curtinha, e a trava sumiria logo depois do `SELECT`, antes de o worker enviar qualquer coisa.
  É o `await using` que garante o rollback se algo explodir no meio (mesma ideia do
  `RegisterUserUseCase`).
- **`FromSql` em vez do LINQ (`Where`/`OrderBy`/`Take`).** O EF Core não tem um jeito em LINQ de
  escrever `FOR UPDATE SKIP LOCKED`, então escrevemos o SQL na mão. Detalhes:
  - o resultado continua sendo `OutboxMessage` **rastreado** pelo EF: o `MarkPublished` muda a
    entidade e o `SaveChangesAsync` gera o `UPDATE`, como antes;
  - `SELECT *` funciona porque as colunas têm os nomes que o EF espera (`snake_case`, D1);
  - o `{BatchSize}` vira um **parâmetro** do SQL, não texto colado (a mesma proteção contra SQL
    injection do `InboxService`).
- **O `ORDER BY occurred_on` continua** (R4): cada lote sai do mais antigo para o mais novo.
- **Um `SaveChangesAsync` só, no fim.** Antes, o worker gravava depois de **cada** envio. Dentro de
  uma transação isso não adianta: nada fica valendo de verdade antes do `Commit`. Então gravamos tudo
  de uma vez. O lado ruim: se a instância cair no meio do lote, o lote **inteiro** volta para
  `PENDING` e é reenviado (até 20 mensagens repetidas, em vez de 1). É raro, e o Inbox absorve.
- **O `break` no erro agora vai para o `SaveChanges` lá embaixo**, que grava a tentativa que falhou
  (`attempt_count`, `last_error`) e solta as travas (R5).

**Por que isso resolve cada requisito:**

| Requisito | Quem resolve |
|-----------|--------------|
| R1 — um worker por mensagem | `FOR UPDATE`: duas transações nunca travam a mesma linha |
| R2 — não esperar | `SKIP LOCKED`: pula as travadas e pega as próximas |
| R3 — worker que morre | a conexão cai → o Postgres desfaz a transação e solta as travas |
| R4 — ordem | `ORDER BY occurred_on`, dentro de cada lote |
| R5 — RabbitMQ fora | o mesmo `MarkAttemptFailed` + `break`, agora gravado no fim |
| R6 — `schema.sql` | nenhuma coluna nova |

---

## Como testar

Você vai rodar **duas instâncias** da API, uma em cada terminal, gravando o log num arquivo para dar
para contar depois. (Os arquivos `*.log` já estão no `.gitignore`.)

**Terminal 1** (porta 5247, roda os testes e compila):

```bash
./scripts/start-api.sh | tee api-5247.log
```

**Terminal 2** (porta 5248). Espere o terminal 1 terminar de compilar e subir, e use `--no-build`
(duas compilações ao mesmo tempo brigam pelos mesmos arquivos):

```bash
ASPNETCORE_ENVIRONMENT=Development ASPNETCORE_URLS=http://localhost:5248 dotnet run --project src/Api/Api.csproj --no-build --no-launch-profile | tee api-5248.log
```

**Terminal 3**, para os comandos abaixo. Este cria **200 eventos `PENDING` de uma vez**, como se 200
pessoas tivessem se cadastrado no mesmo instante (são eventos de teste, com ids inventados):

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -c "insert into shared.outbox_messages (id, event_type, payload, occurred_on, status, attempt_count) select id, 'users.user-registered', json_build_object('eventId', id, 'userId', gen_random_uuid(), 'occurredOn', now())::text, now() + n * interval '1 millisecond', 'PENDING', 0 from (select gen_random_uuid() as id, n from generate_series(1, 200) as n) as s"
```

E estes contam o que aconteceu: quantos envios cada instância fez, quantas repetidas o consumer
ignorou, e quantas linhas ainda estão `PENDING`:

```bash
grep -c "Outbox: evento" api-5247.log api-5248.log
```

```bash
grep -c "Mensagem repetida" api-5247.log api-5248.log
```

```bash
docker exec ecommerce-postgres psql -U postgres -d ecommerce -tAc "select count(*) from shared.outbox_messages where status = 'PENDING'"
```

**1. Antes do passo: ver o problema.** Com o código **antigo**, suba as duas instâncias, crie os 200
eventos, espere uns 20 segundos e conte. No meu teste:

```
Outbox: evento       →  api-5247.log:200   api-5248.log:200
Mensagem repetida    →  api-5247.log:18    api-5248.log:182
```

**400 envios para 200 eventos**: as duas instâncias enviaram **tudo**. E 200 repetidas no consumer
(o Inbox segurou, mas o trabalho foi feito em dobro). Pare as duas instâncias (Ctrl+C) e apague os
logs (`rm api-*.log`) antes do próximo teste.

**2. Depois do passo: cada evento uma vez (R1, R2).** Com o código novo, repita tudo. No meu teste:

```
Outbox: evento       →  api-5247.log:100   api-5248.log:100
Mensagem repetida    →  api-5247.log:0     api-5248.log:0
```

As duas instâncias trabalharam, dividiram o serviço meio a meio e **nenhuma** mensagem saiu
repetida. E a contagem de `PENDING` termina em **0**: as 200 linhas foram para `PUBLISHED`.

**3. Um worker que morre (R3).** Aqui você faz o papel de um worker que trava as linhas e "morre"
antes de terminar. Crie **50** eventos (o mesmo `insert`, trocando `generate_series(1, 200)` por
`generate_series(1, 50)`) **com as duas instâncias paradas**. Depois abra um `psql` interativo:

```bash
docker exec -it ecommerce-postgres psql -U postgres -d ecommerce
```

E, dentro dele, trave as 20 mais antigas, **sem** dar `commit`:

```sql
begin;
select id from shared.outbox_messages where status = 'PENDING' order by occurred_on limit 20 for update skip locked;
```

Agora suba as duas instâncias e, uns segundos depois, rode a contagem de `PENDING` (no terminal 3).
Ela mostra **20**: as instâncias **pularam** as 20 travadas e enviaram as outras 30, sem ficar
esperando (R2). Agora "mate" o worker: saia do `psql` com `\q`, sem `commit`. A conexão cai, o
Postgres solta as travas, e na rodada seguinte as 20 são enviadas. A contagem de `PENDING` vai a **0**. No meu teste, o log mostrou
os lotes saindo em paralelo e as presas saindo logo depois da queda:

```
instância A: 16:27:39  eventos 21 a 40
instância B: 16:27:39  eventos 41 a 50
             16:27:44  eventos 1 a 20   ← as que estavam presas com o worker "morto"
```

**4. RabbitMQ fora do ar (R5).** Com uma ou duas instâncias, `docker stop ecommerce-rabbitmq`, crie
uns 5 eventos e espere uns segundos. As linhas ficam `PENDING` com `attempt_count` subindo e o log
mostra `Outbox: falha ao enviar ...`. Religue com `docker start ecommerce-rabbitmq`: na próxima
rodada depois de ele voltar, as 5 saem, sem repetida. (No meu teste, para não derrubar o RabbitMQ de
verdade, apaguei e recriei o *virtual host* de teste: mesmo efeito.)

> **Atenção:** com o RabbitMQ parado, **não reinicie** a API. Ela não sobe sem ele (o "Para pensar
> 2" do passo 05 continua valendo).

**5. Nada mais mudou.** Um cadastro novo pelo `curl` continua dando `201` e uma linha
`Carrinho seria aberto`.

Os eventos de teste ficam no banco (Outbox e Inbox). Não atrapalham em nada.

---

## Para pensar

**1. A transação fica aberta enquanto o worker fala com o RabbitMQ.** Durante o envio do lote, a
conexão com o banco fica presa e as linhas travadas. Para 20 mensagens que saem em milissegundos,
tudo bem. Mas se cada envio demorasse segundos (um serviço externo lento), seria ruim: transações
longas seguram recursos do banco. Regra geral: **não deixe transação aberta durante chamada de rede**,
a não ser que ela seja rápida e o ganho em simplicidade compense, como aqui.

**2. Por que não usar as colunas `claim_id` e `claimed_on`?** O `schema.sql` prevê outra solução, a
**reserva com prazo** (*lease*): numa transação curtinha, o worker faz um `UPDATE` que marca as linhas
como `PROCESSING`, com o seu `claim_id` e a hora em `claimed_on`, e faz o `Commit` na hora. Depois
envia **sem** transação aberta. Se ele morrer, outro worker considera "abandonadas" as linhas
`PROCESSING` com `claimed_on` antigo (mais de 1 minuto, por exemplo) e pega de volta. Resolve o
"Para pensar 1", mas custa uma migration, um prazo para ajustar e mais código. Fica como desafio, ou
como passo futuro se o envio ficar lento.

**3. Concorrência otimista x pessimista.** O `FOR UPDATE` é **pessimista**: trava antes, porque espera
conflito. A outra família é a **otimista**: não trava nada, e na hora de gravar confere se alguém
mudou a linha no meio (a coluna `version` do `schema.sql`, com o `.IsConcurrencyToken()` da colinha
das decisões). É a ferramenta do estoque, quando chegarem os pedidos: muita gente lendo o mesmo
produto e pouca gente comprando o último item ao mesmo tempo.

**4. Próximo item do mapa: Paralelismo.** Hoje cada worker envia as 20 mensagens do lote **uma de
cada vez**. Dava para enviar várias ao mesmo tempo? O que poderia dar errado com o `DbContext` (que
não pode ser usado por duas threads)?

---

## Checklist

- [x] Teste 1 (antes do passo): ver as mensagens saindo em dobro com duas instâncias.
- [x] Substituir o `PublishPendingAsync` no `OutboxProcessor.cs` (seção 1).
- [x] `dotnet build` sem avisos.
- [x] Teste 2: 200 eventos, duas instâncias, 200 envios e nenhuma repetida (R1, R2).
- [x] Teste 3: worker que morre com linhas travadas (R3).
- [x] Teste 4: RabbitMQ fora do ar (R5).
- [x] Teste 5: cadastro continua funcionando.
- [x] Marcar o passo como ✅ na [spec da feature](../spec.md) e adicionar uma linha no [roadmap](../../../roadmap.md#histórico).
