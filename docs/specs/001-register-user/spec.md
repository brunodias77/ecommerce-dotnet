# TASK-001 - UC-001 - RegisterUser

**Superfície:** Frontend principal (E-commerce)

**Feature:** Cadastro de usuário com perfil, preferências e verificação de e-mail.

**Backend:** `POST /api/v1/auth/register` · entities `User` (Identity), `Profile`, `NotificationPreferences` · use case `RegisterUserUseCase`.

**Consumidor:** Tela de cadastro (username, e-mail, senha); módulo Cart consome `UserRegistered` para abrir carrinho.

**Algoritmo:**

1. Receber `username`, `email` e `password`; validar formato com `Notification` (`Email` VO do domínio).
2. Criar usuário via `UserManager.CreateAsync` (política de senha do Identity); duplicidade de `NormalizedEmail`/`NormalizedUserName` → 409.
3. Na mesma transação: criar `users.profiles` (`Profile.Create`) e `users.notification_preferences` (`NotificationPreferences.CreateDefault`); atribuir role `Customer`.
4. Gerar token de confirmação de e-mail do Identity (`GenerateEmailConfirmationTokenAsync`).
5. Gravar `UserRegisteredIntegrationEvent` no outbox na mesma transação (dispara e-mail de verificação e abertura de carrinho).
6. Retornar `201` com `{userId, email}`. **Não emite sessão** — o cadastro não loga; o usuário passa pela TASK-004 depois de confirmar o e-mail.

**Aceite:** Usuário criado com perfil, preferências e role padrão; e-mail/username duplicado retorna 409; evento no outbox na mesma transação; senha nunca logada; resposta não contém token algum.

**Rate limit:** policy `auth-credential`, duas dimensões. Cota de `ip:{hmac}` consumida no middleware **antes** de validar o body profundamente; cota de `email:{hmac(normalizedEmail)}` consumida depois de normalizar o e-mail e **antes** de tocar no Identity — sem consultar se a conta existe. Cota excedida → `429 application/problem+json` com `RATE_LIMIT_EXCEEDED` e `Retry-After`, sem `UserManager.CreateAsync`, sem perfil e sem Outbox. Duplicidade continua 409: o limiter não substitui a constraint.

**Redis:** perfil `Security` (fail-closed) para as duas cotas; indisponibilidade retorna 503, nunca 429 falso nem passagem livre. Janela deslizante compartilhada ou script Lua atômico — nunca `GET` seguido de `INCR`.

**Resiliência:** nenhum circuito no `RegisterUserUseCase`. O e-mail de verificação sai pelo consumer de `UserRegistered` no pipeline `notification-email-{provider}`, com idempotência por `EventId`. Circuito aberto mantém a entrega pendente na retry queue; só confirmação do provedor marca o envio como concluído.

**Concorrência:** pre-check de e-mail/username serve apenas para a mensagem amigável. Os índices únicos de `NormalizedEmail`, `NormalizedUserName`, perfil e preferências arbitram duas criações simultâneas. Traduzir **somente** a constraint conhecida para 409 — não tratar toda `DbUpdateException` como duplicidade.

**Eventos:** domain `UserRegistered` (levantado só depois que o Identity aceitar a criação) e `EmailVerificationRequested` (carrega `VerificationRequestId`; o token fica em armazenamento local protegido). Integração: `UserRegisteredIntegrationEventV1` → `cart`, payload `UserId` + `OccurredOn`, **sem e-mail**.

**Observabilidade:** counter `btree.users.registration` com `outcome` fechado em `ok|validation|duplicate|unexpected_error`; e-mail/username nunca viram tag. Medir duração do cadastro e idade do evento até a criação do carrinho e o envio do e-mail. Dashboard separa cadastro confirmado no banco de efeitos assíncronos pendentes. Alertar se `UserRegistered` envelhecer além do SLO ou cair em `Failed`/DLQ — sem desfazer o usuário por falha de e-mail ou de carrinho.

**Aceite complementar:** rajada não cria contas nem mensagens de Outbox além da cota; IP e e-mail não aparecem em chave Redis, log ou tag de métrica; duas instâncias compartilham exatamente a mesma cota; indisponibilidade do provedor de e-mail não desfaz o cadastro nem impede a abertura do carrinho.

---

## Fatias (passos)

A feature é entregue aos poucos, um conceito por passo. Os passos 01 e 02 foram documentados depois de
prontos (reconstruídos a partir do código); 03 e 04 guardam o tutorial original.

| # | Passo | Conceito | Status |
|---|-------|----------|--------|
| 01 | [Base: produtos, cadastro e Clean Architecture](01-base/spec.md) | Base do projeto | ✅ |
| 02 | [Evento `UserRegistered` publicado no RabbitMQ](02-rabbitmq/spec.md) | RabbitMQ | ✅ |
| 03 | [Evento gravado na mesma transação](03-outbox/spec.md) | Outbox | ✅ |
| 04 | [Consumer do Cart processa cada evento uma vez](04-inbox/spec.md) | Inbox | ✅ |
| 05 | [Não perder mensagens: retry e dead letter](05-dead-letter/spec.md) | RabbitMQ (DLQ) | ✅ |
| 06 | [Dois workers do Outbox sem envio em dobro](06-outbox-concurrency/spec.md) | Concorrência | ✅ |
| 07 | [Esvaziar a caixa de saída mais rápido](07-outbox-parallelism/spec.md) | Paralelismo | 🚧 |
