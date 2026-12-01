# Roadmap

Onde estamos na jornada. Cada passo mora em `docs/specs/<feature>/<passo>/`, com dois arquivos:

- `spec.md`: **o quê e por quê**. O problema, os requisitos e os critérios de aceite. Leia primeiro e,
  se quiser, tente pensar na solução antes de abrir o plano.
- `plan.md`: **como**. Os conceitos novos, o código comentado para você digitar, os comandos de teste
  e um checklist no fim.

As regras que valem para tudo estão em [decisions.md](decisions.md).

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

## Passo atual

**07 — Paralelismo: esvaziar a caixa de saída mais rápido** (TASK-001, fatia 7)
→ [spec](specs/001-register-user/07-outbox-parallelism/spec.md) · [plan](specs/001-register-user/07-outbox-parallelism/plan.md)

---

## Histórico

_(resumo de uma linha de cada passo concluído)_

- Base do projeto: produtos (`/api/v1/products`) e cadastro de usuário (`/api/v1/auth/register`, TASK-001 fatia 1) com Identity, Problem Details (RFC 9457), Serilog no console e cadastros simultâneos respondendo 409. → [spec](specs/001-register-user/01-base/spec.md) · [plan](specs/001-register-user/01-base/plan.md)
- Clean Architecture: casos de uso com `IUseCase` (Input/Output + `Result`), repositórios, `IUnitOfWork` e `IIdentityService` no `Application`; implementações na `Infrastructure`; erros nos catálogos `UserErrors` e `ProductErrors` (D7). → [spec](specs/001-register-user/01-base/spec.md) · [plan](specs/001-register-user/01-base/plan.md)
- RabbitMQ (TASK-001 fatia 2): `UserRegisteredIntegrationEventV1` publicado por `IEventPublisher` → `RabbitMqPublisher`, exchange `ecommerce.events`, fila `cart.user-registered` e o `UserRegisteredConsumer`. → [spec](specs/001-register-user/02-rabbitmq/spec.md) · [plan](specs/001-register-user/02-rabbitmq/plan.md)
- Outbox (TASK-001 fatia 3): o evento vai para `shared.outbox_messages` na mesma transação do usuário (`OutboxEventPublisher`) e o `OutboxProcessor` envia ao RabbitMQ a cada 2 s; script `new-migration.sh` para criar migrations. → [spec](specs/001-register-user/03-outbox/spec.md) · [plan](specs/001-register-user/03-outbox/plan.md)
- Inbox (TASK-001, fatia 4): `shared.inbox_messages` com chave (`consumer_module`, `message_id`) e `INSERT ... ON CONFLICT DO NOTHING` no `InboxService`; o `HandleUserRegisteredUseCase` anota e faz o efeito na mesma transação, e mensagem repetida vira "ignorada". → [spec](specs/001-register-user/04-inbox/spec.md) · [plan](specs/001-register-user/04-inbox/plan.md)
- Dead letter (TASK-001, fatia 5): fila `cart.user-registered` do tipo quorum com `x-delivery-limit` e dead letter `cart.user-registered.dead-letter`; mensagem com defeito vai direto, falha passageira volta para a fila (até 5 entregas) e desligar a API no meio não perde a mensagem. → [spec](specs/001-register-user/05-dead-letter/spec.md) · [plan](specs/001-register-user/05-dead-letter/plan.md)
- Concorrência da Outbox (TASK-001, fatia 6) usa `FOR UPDATE SKIP LOCKED` para dividir os lotes. Duas instâncias publicaram 200 eventos sem repetição, e o worker ativo retomou as mensagens travadas após a queda do outro. → [spec](specs/001-register-user/06-outbox-concurrency/spec.md) · [plan](specs/001-register-user/06-outbox-concurrency/plan.md)
