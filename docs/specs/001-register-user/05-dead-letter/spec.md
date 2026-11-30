# Passo 05 — Não perder mensagens: tentar de novo e Dead Letter Queue

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** RabbitMQ (dead letter) ·
**Como fazer:** [plan.md](plan.md) · **Status:** ✅ concluído

> Leia esta spec primeiro. Se quiser treinar, tente imaginar a solução (o que muda no consumer? o
> que o RabbitMQ pode fazer sozinho?) antes de abrir o `plan.md`.

---

## Problema

O `catch` do `UserRegisteredConsumer` faz isto para **qualquer** erro:

```csharp
await channel.BasicNackAsync(delivery.DeliveryTag, multiple: false, requeue: false); // descarta
```

Ou seja:

- **O Postgres fica fora do ar por 5 segundos** → todas as mensagens que chegarem nesse tempo são
  jogadas fora. O usuário se cadastrou, mas o carrinho **nunca** vai abrir.
- **A API é desligada no meio do processamento** (Ctrl+C, deploy) → o `stoppingToken` cancela o
  caso de uso, a `OperationCanceledException` cai no mesmo `catch`, e a mensagem também é jogada fora.

Antes do Inbox, descartar era o "menos pior": devolver para a fila podia processar duas vezes.
**Agora o Inbox existe**, então reprocessar é seguro. Dá para devolver sem medo.

É o "Para pensar 1" do passo do Inbox, e o que a TASK-001 chama de "Failed/DLQ".

## A ideia: dois tipos de erro

| Tipo | Exemplo | Tentar de novo resolve? | O que fazer |
|------|---------|-------------------------|-------------|
| **Mensagem com defeito** | o corpo não é JSON, falta o `eventId` | Nunca. Vai falhar sempre igual. | Direto para a dead letter |
| **Falha passageira** | banco fora do ar, timeout | Provavelmente, daqui a pouco. | Devolver para a fila. Depois de 5 entregas, dead letter |

É como os Correios com uma carta: se ninguém estava em casa, o carteiro **tenta de novo** outro dia.
Depois de algumas tentativas, ou se o endereço nem existe, a carta vai para o **setor de devolvidas**.
Ela não vai para o lixo: fica lá até alguém resolver.

A **dead letter queue** (DLQ) é esse setor de devolvidas: uma fila separada, que ninguém consome
automaticamente, onde ficam guardadas as mensagens que não deu para processar.

## Requisitos

Formato **EARS**: "QUANDO <gatilho>, <quem> DEVE <resultado>". Cada requisito tem um gatilho e um
resultado que dá para testar.

- **R1.** QUANDO a mensagem não for um `UserRegistered` válido (não é JSON, ou falta `eventId`/`userId`),
  o consumer DEVE mandá-la para a dead letter, sem tentar de novo.
- **R2.** QUANDO o processamento falhar por qualquer outro motivo, o consumer DEVE devolver a
  mensagem para a fila, esperando um pouco antes, para dar tempo de o problema passar.
- **R3.** QUANDO a mesma mensagem tiver sido entregue 5 vezes sem sucesso, o RabbitMQ DEVE movê-la
  para a dead letter.
- **R4.** QUANDO a API desligar no meio do processamento de uma mensagem, a mensagem DEVE voltar para
  a fila (nem descartada, nem mandada para a dead letter).
- **R5.** O caminho feliz e o tratamento de mensagens repetidas (Inbox) NÃO DEVEM mudar.

## Critérios de aceite

- [x] **(R5)** Cadastro novo → `201` e uma linha `Carrinho seria aberto` no log.
- [x] **(R1)** Publicar `isso nao e json` → uma linha de erro no log, nenhuma nova tentativa, **1**
  mensagem na dead letter.
- [x] **(R2)** Banco "cai" e volta na 3ª tentativa → log com as falhas numeradas (entrega 1, 2, 3 de 5)
  e depois `Carrinho seria aberto`. Dead letter não recebe nada.
- [x] **(R3)** Banco não volta → **exatamente 5** entregas no log, depois a mensagem aparece na dead letter.
- [x] **(R5)** Reprocessar uma mensagem da dead letter duas vezes → a 1ª abre o carrinho, a 2ª vira
  `Mensagem repetida ignorada`.
- [x] **(R4)** Desligar a API com uma mensagem no meio do processamento → log `volta para a fila`, e a
  mensagem continua na `cart.user-registered`.

## Fora do escopo

- **Fila de espera com TTL** (*backoff* sem travar o consumer). Neste passo a espera é um
  `Task.Delay` no próprio consumer.
- **Alerta** quando a dead letter tiver mensagens (a TASK-001 pede, em "Observabilidade").
- **API subir com o RabbitMQ fora do ar.** Problema real, mas é de outro conceito (resiliência /
  Circuit Breaker).
- **Dead letter para o `OutboxProcessor`.** O lado de quem publica continua igual.
