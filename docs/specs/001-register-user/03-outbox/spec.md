# Passo 03 — Outbox: nunca mais perder um evento

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** Outbox Pattern ·
**Como fazer:** [plan.md](plan.md) · **Status:** ✅ concluído

---

## Problema

No passo do RabbitMQ, o cadastro gravava em **dois lugares**: o Postgres (usuário, perfil,
preferências) e o RabbitMQ (o evento `UserRegistered`). Nenhuma transação cobre os dois ao mesmo
tempo. Com o RabbitMQ fora do ar, a Ana era salva no banco, recebia **500**, e o aviso dela se
perdia para sempre: o carrinho dela nunca abriria.

## A ideia

Se o problema é gravar em dois lugares, grava num só. O evento vira uma linha no **mesmo banco**,
na **mesma transação** do usuário. Enviar para o RabbitMQ vira um trabalho separado, que pode falhar
e tentar de novo quantas vezes precisar.

É a **caixa de saída** do e-mail: quando você clica em "enviar" sem internet, o e-mail não some. Ele
fica na caixa de saída, e o programa envia sozinho quando a conexão voltar.

## Requisitos

- **R1.** QUANDO um usuário for cadastrado, o sistema DEVE gravar o evento `UserRegistered` em
  `shared.outbox_messages`, com status `PENDING`, na mesma transação do usuário.
- **R2.** QUANDO o RabbitMQ estiver fora do ar, o cadastro DEVE continuar respondendo `201`.
- **R3.** A cada 2 segundos, um worker DEVE enviar ao RabbitMQ os eventos `PENDING`, dos mais antigos
  para os mais novos, e marcar cada um como `PUBLISHED` com a data de envio.
- **R4.** QUANDO o envio falhar, o evento DEVE continuar `PENDING`, com `attempt_count` somado e o
  erro em `last_error`, para ser tentado de novo na próxima rodada.
- **R5.** QUANDO a transação do cadastro for desfeita, o evento NÃO DEVE ficar gravado.
- **R6.** O caso de uso continua dependendo só do `IEventPublisher`: a troca acontece na `Infrastructure`.

## Critérios de aceite

- [x] **(R1, R3)** Cadastro novo → linha `PENDING` que vira `PUBLISHED` uns 2 segundos depois, e o
  consumer escreve `Carrinho seria aberto`.
- [x] **(R2, R4)** Com o RabbitMQ parado → `201`, a linha fica `PENDING` com `attempt_count` subindo.
  Ao religar o RabbitMQ, ela é enviada na próxima rodada.
- [x] **(R5)** Com `users.profiles` renomeada → `500` e **nenhuma** linha nova na caixa de saída.
- [x] Cadastro repetido continua `409`; 20 cadastros simultâneos do mesmo e-mail → 1 × `201`,
  19 × `409` e **um** evento só.

## Fora do escopo

- **Mensagem enviada duas vezes** (a API cai entre enviar e marcar `PUBLISHED`) → passo 04, Inbox.
- **Dois workers lendo as mesmas linhas** (`PROCESSING`, `claim_id`) → Concorrência.
- **Esperar mais entre as tentativas** (`next_attempt_on`) → Circuit Breaker.
