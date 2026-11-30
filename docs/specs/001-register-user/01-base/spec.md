# Passo 01 — Base: produtos, cadastro de usuário e Clean Architecture

**Feature:** [TASK-001 — RegisterUser](../spec.md) · **Conceito:** base do projeto ·
**Como fazer:** [plan.md](plan.md) · **Status:** ✅ concluído

> Esta spec foi escrita depois do passo, a partir do código e da TASK-001. Ela junta duas entregas
> do histórico: a base (produtos + cadastro) e a reorganização em Clean Architecture.

---

## Problema

Para estudar mensageria, Outbox, Inbox e o resto do mapa, primeiro é preciso uma API de verdade, com
banco, regras de negócio e erros bem tratados. E ela precisa estar organizada de um jeito que permita
trocar peças (ex.: "publicar evento" mudar de RabbitMQ para Outbox) sem reescrever as regras.

## A ideia

Duas funcionalidades pequenas, mas completas:

- **Produtos**: cadastrar e buscar pelo id. O "olá, mundo" de banco, validação e Problem Details.
- **Cadastro de usuário** (TASK-001, itens 1, 2, 3 e 6): login pelo ASP.NET Identity, perfil e
  preferências na mesma transação, e `409` correto mesmo com cadastros simultâneos.

Organizadas em quatro camadas (Clean Architecture): `Domain` (regras), `Application` (casos de uso,
só com interfaces), `Infrastructure` (EF Core, Identity, Postgres) e `Api` (Controllers). É como um
restaurante: o cozinheiro (Application) segue a receita sem saber de qual fornecedor (Infrastructure)
veio o ingrediente, e o garçom (Api) só leva e traz pedidos.

## Requisitos

**Produtos**

- **R1.** QUANDO `POST /api/v1/products` receber dados válidos, a API DEVE criar o produto e responder
  `201` com o header `Location` apontando para `GET /api/v1/products/{id}`.
- **R2.** QUANDO os dados forem inválidos (SKU ou nome vazio/longo, preço ou estoque negativo), a API
  DEVE responder `400` com **todos** os erros de uma vez, no formato RFC 9457 (D6).
- **R3.** QUANDO o SKU já existir, a API DEVE responder `409` (`PRODUCT_SKU_TAKEN`), inclusive com dois
  cadastros simultâneos do mesmo SKU (quem decide é o índice único `uq_products_sku`).
- **R4.** QUANDO `GET /api/v1/products/{id}` não achar o produto, a API DEVE responder `404`.

**Cadastro de usuário**

- **R5.** QUANDO `POST /api/v1/auth/register` receber username, e-mail e senha válidos, a API DEVE criar
  o login (Identity), a role `Customer`, o perfil e as preferências **na mesma transação**, e responder
  `201` com `{userId, email}`, sem token nem sessão.
- **R6.** QUANDO o formato for inválido, ou a senha não seguir a política (8+ caracteres, número,
  minúscula e maiúscula), a API DEVE responder `400` com os erros do catálogo `UserErrors` (D7).
- **R7.** QUANDO o e-mail ou o username já existirem, a API DEVE responder `409`, inclusive com
  cadastros simultâneos: só as constraints `EmailIndex` e `UserNameIndex` viram `409`; qualquer outro
  erro de banco é `500`.
- **R8.** QUANDO qualquer parte da gravação falhar, NADA DEVE ficar salvo (nem o login).

**Organização**

- **R9.** Os casos de uso NÃO DEVEM depender de EF Core, Identity, Npgsql ou HTTP: só de interfaces
  (`IUseCase`, repositórios, `IUnitOfWork`, `IIdentityService`) e devolvem `Result`.
- **R10.** O banco DEVE seguir o `db/schema.sql` (nomes `snake_case`, schemas `catalog` e `users`),
  criado por migrations do EF Core.

## Critérios de aceite

- [x] **(R1, R4)** Cadastrar um produto → `201` + `Location`; buscar pelo id → `200`; id inexistente → `404`.
- [x] **(R2)** `{ "sku": "", "name": "", "price": -1, "stock": -5 }` → `400` com 4 erros.
- [x] **(R3)** SKU repetido → `409`.
- [x] **(R5)** Cadastro válido → `201` com `userId` e `email`; linhas em `AspNetUsers`, `AspNetUserRoles`,
  `profiles` e `notification_preferences`.
- [x] **(R6)** `{ "username": "a", "email": "nao-e-email", "password": "" }` → `400` com 3 erros.
- [x] **(R7)** 20 cadastros simultâneos do mesmo e-mail → 1 × `201` e 19 × `409`.
- [x] **(R8)** Com `users.profiles` renomeada → `500` e nenhum usuário salvo.
- [x] Corpo que não é JSON → `400` com `INVALID_REQUEST_BODY`; rota inexistente → `404` em Problem Details.

## Fora do escopo

- Token de confirmação de e-mail e eventos (TASK-001, itens 4 e 5) → o evento chega no passo 02.
- Login e sessão (TASK-004). Rate limit, Redis e observabilidade da TASK-001 → passos futuros do mapa.
- Testes automatizados (as pastas `tests/` ainda estão vazias).
