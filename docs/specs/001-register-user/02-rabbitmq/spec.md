# Passo 02 — RabbitMQ: avisar o resto do sistema que alguém se cadastrou

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** RabbitMQ (mensageria) ·
**Como fazer:** [plan.md](plan.md) · **Status:** ✅ concluído

> Esta spec foi escrita depois do passo, a partir do código e da TASK-001.

---

## Problema

Quando alguém se cadastra, outras partes do sistema precisam reagir: o módulo **Cart** abre um
carrinho e, no futuro, o módulo de **e-mail** manda a verificação. Se o `RegisterUserUseCase`
chamasse cada um deles diretamente:

- ele teria que **conhecer** todos os interessados (e mudar a cada interessado novo);
- o cadastro ficaria **esperando** cada um terminar;
- se o Cart estivesse fora do ar, o **cadastro** falharia junto.

## A ideia

Um **correio** entre as partes do sistema. O cadastro só deixa um aviso, "um usuário se cadastrou",
e segue a vida. Quem tiver interesse pega o aviso na sua própria caixa postal, no seu tempo.

É como o mural de avisos do prédio: o síndico cola o aviso uma vez, e cada morador lê quando passar.
O síndico não precisa bater de porta em porta, nem saber quem mora em cada apartamento.

## Requisitos

- **R1.** QUANDO um usuário for cadastrado com sucesso, o sistema DEVE publicar o evento
  `UserRegisteredIntegrationEventV1` (`EventId`, `UserId`, `OccurredOn`) na exchange `ecommerce.events`,
  com a routing key `users.user-registered`.
- **R2.** O evento NÃO DEVE conter o e-mail (TASK-001: quem precisar, busca pelo `UserId`).
- **R3.** O evento só DEVE ser publicado **depois** do Commit: nunca avisar de um usuário que não foi salvo.
- **R4.** O módulo Cart DEVE ter a sua própria fila (`cart.user-registered`), ligada à exchange pela
  routing key, e um consumer que roda junto com a API.
- **R5.** O consumer DEVE confirmar (`ack`) a mensagem só depois de processá-la (`autoAck: false`).
- **R6.** O `Application` NÃO DEVE conhecer o RabbitMQ: ele depende de um `IEventPublisher`.
- **R7.** A exchange, a fila e as mensagens DEVEM sobreviver a um restart do RabbitMQ (`durable` e `Persistent`).

## Critérios de aceite

- [x] **(R1, R4, R5)** Cadastro novo → `201` e, no log, `Carrinho seria aberto para o usuário ...`.
- [x] **(R4)** No painel (http://localhost:15672), a exchange `ecommerce.events` existe e a fila
  `cart.user-registered` está ligada a ela por `users.user-registered`.
- [x] **(R2)** O JSON da mensagem tem só `eventId`, `userId` e `occurredOn`.
- [x] **(R3)** Cadastro que falha (validação, `409`) não publica nada.

## Fora do escopo

- **O que acontece se o RabbitMQ cair entre o Commit e a publicação.** Descoberto no teste deste
  passo: o usuário fica salvo, a resposta é `500` e o aviso se perde → passo 03, Outbox.
- **Abrir o carrinho de verdade.** O consumer só escreve no log; o módulo Cart ainda não existe.
- **Mensagens repetidas** → passo 04, Inbox. **Mensagens com defeito** → passo 05, dead letter.
