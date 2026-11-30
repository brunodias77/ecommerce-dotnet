# Passo 04 — Inbox: processar cada mensagem uma vez só

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** Inbox Pattern ·
**Como fazer:** [plan.md](plan.md) · **Status:** ✅ concluído

---

## Problema

O `OutboxProcessor` envia a mensagem e **só depois** marca `PUBLISHED`. Se a API cair entre as duas
coisas, a mensagem sai de novo quando ela voltar. O próprio RabbitMQ também pode entregar repetido
(por exemplo, se a conexão cair antes de o `ack` chegar). Mensageria é sempre "pelo menos uma vez".

Hoje, uma entrega repetida vira só uma linha a mais no log. Quando o Cart existir de verdade, seriam
**dois carrinhos** para o mesmo usuário.

## A ideia

O espelho do Outbox: o Outbox anota o que **sai**, o Inbox anota o que **entra**. Antes de
processar, o consumer anota o `EventId`. A chave da tabela não deixa anotar o mesmo `EventId` duas
vezes. Se a anotação não entrou, a mensagem é repetida.

É o porteiro de uma festa com a lista de convidados: na primeira vez, ele risca o número do convite
e deixa entrar. Se alguém aparecer de novo com o mesmo convite, o número já está riscado.

## Requisitos

- **R1.** QUANDO o consumer do Cart receber um `UserRegistered`, ele DEVE anotar (`cart`, `EventId`)
  em `shared.inbox_messages` **na mesma transação** do efeito (abrir o carrinho).
- **R2.** QUANDO a mensagem já estiver anotada para o `cart`, o consumer NÃO DEVE repetir o efeito,
  e DEVE dar `ack` mesmo assim (a mensagem sai da fila).
- **R3.** QUANDO duas entregas da mesma mensagem chegarem ao mesmo tempo, só uma DEVE fazer o efeito.
  Quem decide é o banco (chave primária), não um "consulta e depois insere".
- **R4.** Outro módulo (ex.: `email`) DEVE poder anotar a mesma mensagem para ele: a chave é o par
  (`consumer_module`, `message_id`).
- **R5.** QUANDO o efeito falhar, a anotação DEVE ser desfeita junto (rollback).

## Critérios de aceite

- [x] **(R1)** Cadastro novo → uma linha `Carrinho seria aberto` e uma linha `PROCESSED` no Inbox.
- [x] **(R2)** Voltar a mensagem do Outbox para `PENDING` → o worker envia de novo e o log mostra
  `Mensagem repetida ignorada`. O Inbox continua com **uma** linha para o evento.
- [x] **(R2)** Publicar o mesmo evento várias vezes pelo painel do RabbitMQ → todas ignoradas,
  nenhum carrinho a mais.
- [x] Nada mais mudou: cadastro `201`, e 20 cadastros simultâneos do mesmo e-mail → 1 × `201`, 19 × `409`.

## Fora do escopo

- **Mensagem com defeito ou falha passageira** (hoje ela é descartada) → passo 05, dead letter.
- **Limpar linhas antigas** do Inbox (índice `ix_inbox_messages_consumer_received_on`).
- **Processamentos longos** com `PROCESSING` + `lease_expires_on`.
- **Dois workers do Outbox enviando em dobro** → Concorrência.
