-- =============================================================================
-- ECOMMERCE - MONÓLITO MODULAR (PostgreSQL)
-- =============================================================================
-- Um schema por módulo: users, catalog, cart, orders, payments, coupons.
-- shared: tipos, funções, outbox, inbox e auditoria.
--
-- Regras gerais:
--   - FK física só dentro do mesmo módulo. Entre módulos o id é uma
--     "referência lógica", validada pela aplicação e sincronizada por eventos.
--   - Status são texto em MAIÚSCULO. O DOMAIN aqui documenta os valores;
--     no EF Core vira enum + HasCheckConstraint em cada tabela.
--   - version = concorrência otimista, incrementada pela aplicação (EF Core).
--   - updated_at: aqui por trigger; no projeto o C# preenche ao alterar.
--   - id: o C# gera com Guid.CreateVersion7(); o DEFAULT é só plano B.
--   - Soft delete: UNIQUE sempre como índice parcial WHERE deleted_at IS NULL.
-- =============================================================================

BEGIN;

-- =============================================================================
-- PARTE 1: BASE (extensões, schemas, funções e tipos)
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS "citext";
CREATE EXTENSION IF NOT EXISTS "pg_trgm";

CREATE SCHEMA IF NOT EXISTS users;
CREATE SCHEMA IF NOT EXISTS catalog;
CREATE SCHEMA IF NOT EXISTS cart;
CREATE SCHEMA IF NOT EXISTS orders;
CREATE SCHEMA IF NOT EXISTS payments;
CREATE SCHEMA IF NOT EXISTS coupons;
CREATE SCHEMA IF NOT EXISTS shared;

SET search_path TO public, users, catalog, cart, orders, payments, coupons, shared;

-- Atualiza updated_at em todo UPDATE
CREATE OR REPLACE FUNCTION shared.trigger_set_timestamp()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Tipos de status (DOMAIN = texto com lista de valores permitidos)
CREATE DOMAIN shared.product_status AS VARCHAR(20)
    CHECK (VALUE IN ('DRAFT', 'ACTIVE', 'INACTIVE', 'OUT_OF_STOCK', 'DISCONTINUED'));

CREATE DOMAIN shared.stock_movement_type AS VARCHAR(20)
    CHECK (VALUE IN ('IN', 'OUT', 'ADJUSTMENT', 'RESERVE', 'RELEASE'));

CREATE DOMAIN shared.cart_status AS VARCHAR(20)
    CHECK (VALUE IN ('OPEN', 'MERGED', 'CONVERTED', 'ABANDONED', 'EXPIRED'));

CREATE DOMAIN shared.session_revoked_reason AS VARCHAR(32)
    CHECK (VALUE IN ('USER_LOGOUT', 'USER_REVOKED', 'PASSWORD_CHANGED', 'PASSWORD_RESET',
                     'TOKEN_REUSE', 'MFA_DISABLED', 'ACCOUNT_DELETED', 'ADMIN_REVOKED',
                     'ABSOLUTE_EXPIRED'));

CREATE DOMAIN shared.order_status AS VARCHAR(30)
    CHECK (VALUE IN ('PENDING', 'PAYMENT_PROCESSING', 'PAID', 'PREPARING', 'SHIPPED',
                     'OUT_FOR_DELIVERY', 'DELIVERED', 'CANCELLED', 'REFUNDED', 'FAILED'));

CREATE DOMAIN shared.shipping_method AS VARCHAR(20)
    CHECK (VALUE IN ('STANDARD', 'EXPRESS', 'SAME_DAY', 'PICKUP'));

CREATE DOMAIN shared.cancellation_reason AS VARCHAR(30)
    CHECK (VALUE IN ('CUSTOMER_REQUEST', 'PAYMENT_FAILED', 'OUT_OF_STOCK',
                     'FRAUD_SUSPECTED', 'SHIPPING_ISSUE', 'OTHER'));

CREATE DOMAIN shared.payment_method_type AS VARCHAR(20)
    CHECK (VALUE IN ('CREDIT_CARD', 'DEBIT_CARD', 'PIX', 'BOLETO', 'WALLET', 'BANK_TRANSFER'));

CREATE DOMAIN shared.payment_status AS VARCHAR(30)
    CHECK (VALUE IN ('PENDING', 'PROCESSING', 'AUTHORIZED', 'CAPTURED', 'FAILED', 'CANCELLED',
                     'REFUNDED', 'PARTIALLY_REFUNDED', 'CHARGEBACK', 'EXPIRED'));

CREATE DOMAIN shared.card_brand AS VARCHAR(20)
    CHECK (VALUE IN ('VISA', 'MASTERCARD', 'AMEX', 'ELO', 'HIPERCARD', 'DINERS',
                     'DISCOVER', 'JCB', 'OTHER'));

CREATE DOMAIN shared.transaction_type AS VARCHAR(20)
    CHECK (VALUE IN ('AUTHORIZATION', 'CAPTURE', 'VOID', 'REFUND', 'CHARGEBACK'));

CREATE DOMAIN shared.coupon_type AS VARCHAR(20)
    CHECK (VALUE IN ('PERCENTAGE', 'FIXED_AMOUNT', 'FREE_SHIPPING', 'BUY_X_GET_Y'));

CREATE DOMAIN shared.coupon_status AS VARCHAR(20)
    CHECK (VALUE IN ('DRAFT', 'SCHEDULED', 'ACTIVE', 'PAUSED', 'EXPIRED', 'DEPLETED'));

CREATE DOMAIN shared.coupon_scope AS VARCHAR(20)
    CHECK (VALUE IN ('ALL', 'CATEGORIES', 'PRODUCTS', 'FIRST_PURCHASE', 'SPECIFIC_USERS'));

CREATE DOMAIN shared.outbox_status AS VARCHAR(20)
    CHECK (VALUE IN ('PENDING', 'PROCESSING', 'PUBLISHED', 'FAILED'));

CREATE DOMAIN shared.inbox_status AS VARCHAR(20)
    CHECK (VALUE IN ('PROCESSING', 'PROCESSED', 'FAILED'));

-- Reembolso (usado em orders.refunds e payments.refunds)
CREATE DOMAIN shared.refund_status AS VARCHAR(20)
    CHECK (VALUE IN ('PENDING', 'PROCESSING', 'COMPLETED', 'FAILED'));

-- Contestação no cartão. O resultado final (ganhou/perdeu) fica na coluna "result".
CREATE DOMAIN shared.chargeback_status AS VARCHAR(20)
    CHECK (VALUE IN ('OPEN', 'EVIDENCE_SUBMITTED', 'CLOSED'));


-- =============================================================================
-- PARTE 2: USERS
-- =============================================================================

-- ---------- ASP.NET Core Identity (nomes padrão do EF Core) ----------

CREATE TABLE users."AspNetRoles" (
    "Id"               UUID NOT NULL,
    "Name"             VARCHAR(256),
    "NormalizedName"   VARCHAR(256),
    "ConcurrencyStamp" TEXT,
    CONSTRAINT "PK_AspNetRoles" PRIMARY KEY ("Id")
);

CREATE TABLE users."AspNetUsers" (
    "Id"                   UUID NOT NULL,
    created_at             TIMESTAMPTZ NOT NULL,
    "UserName"             VARCHAR(256),
    "NormalizedUserName"   VARCHAR(256),
    "Email"                VARCHAR(256),
    "NormalizedEmail"      VARCHAR(256),
    "EmailConfirmed"       BOOLEAN NOT NULL,
    "PasswordHash"         TEXT,
    "SecurityStamp"        TEXT,
    "ConcurrencyStamp"     TEXT,
    "PhoneNumber"          TEXT,
    "PhoneNumberConfirmed" BOOLEAN NOT NULL,
    "TwoFactorEnabled"     BOOLEAN NOT NULL,
    "LockoutEnd"           TIMESTAMPTZ,
    "LockoutEnabled"       BOOLEAN NOT NULL,
    "AccessFailedCount"    INTEGER NOT NULL,
    CONSTRAINT "PK_AspNetUsers" PRIMARY KEY ("Id")
);

CREATE TABLE users."AspNetRoleClaims" (
    "Id"         INTEGER GENERATED BY DEFAULT AS IDENTITY,
    "RoleId"     UUID NOT NULL,
    "ClaimType"  TEXT,
    "ClaimValue" TEXT,
    CONSTRAINT "PK_AspNetRoleClaims" PRIMARY KEY ("Id"),
    CONSTRAINT "FK_AspNetRoleClaims_AspNetRoles_RoleId"
        FOREIGN KEY ("RoleId") REFERENCES users."AspNetRoles" ("Id") ON DELETE CASCADE
);

CREATE TABLE users."AspNetUserClaims" (
    "Id"         INTEGER GENERATED BY DEFAULT AS IDENTITY,
    "UserId"     UUID NOT NULL,
    "ClaimType"  TEXT,
    "ClaimValue" TEXT,
    CONSTRAINT "PK_AspNetUserClaims" PRIMARY KEY ("Id"),
    CONSTRAINT "FK_AspNetUserClaims_AspNetUsers_UserId"
        FOREIGN KEY ("UserId") REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE
);

CREATE TABLE users."AspNetUserLogins" (
    "LoginProvider"       TEXT NOT NULL,
    "ProviderKey"         TEXT NOT NULL,
    "ProviderDisplayName" TEXT,
    "UserId"              UUID NOT NULL,
    CONSTRAINT "PK_AspNetUserLogins" PRIMARY KEY ("LoginProvider", "ProviderKey"),
    CONSTRAINT "FK_AspNetUserLogins_AspNetUsers_UserId"
        FOREIGN KEY ("UserId") REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE
);

CREATE TABLE users."AspNetUserRoles" (
    "UserId" UUID NOT NULL,
    "RoleId" UUID NOT NULL,
    CONSTRAINT "PK_AspNetUserRoles" PRIMARY KEY ("UserId", "RoleId"),
    CONSTRAINT "FK_AspNetUserRoles_AspNetRoles_RoleId"
        FOREIGN KEY ("RoleId") REFERENCES users."AspNetRoles" ("Id") ON DELETE CASCADE,
    CONSTRAINT "FK_AspNetUserRoles_AspNetUsers_UserId"
        FOREIGN KEY ("UserId") REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE
);

CREATE TABLE users."AspNetUserTokens" (
    "UserId"        UUID NOT NULL,
    "LoginProvider" TEXT NOT NULL,
    "Name"          TEXT NOT NULL,
    "Value"         TEXT,
    CONSTRAINT "PK_AspNetUserTokens" PRIMARY KEY ("UserId", "LoginProvider", "Name"),
    CONSTRAINT "FK_AspNetUserTokens_AspNetUsers_UserId"
        FOREIGN KEY ("UserId") REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE
);

CREATE INDEX "IX_AspNetRoleClaims_RoleId"  ON users."AspNetRoleClaims" ("RoleId");
CREATE UNIQUE INDEX "RoleNameIndex"        ON users."AspNetRoles" ("NormalizedName");
CREATE INDEX "IX_AspNetUserClaims_UserId"  ON users."AspNetUserClaims" ("UserId");
CREATE INDEX "IX_AspNetUserLogins_UserId"  ON users."AspNetUserLogins" ("UserId");
CREATE INDEX "IX_AspNetUserRoles_RoleId"   ON users."AspNetUserRoles" ("RoleId");
CREATE UNIQUE INDEX "EmailIndex"           ON users."AspNetUsers" ("NormalizedEmail");
CREATE UNIQUE INDEX "UserNameIndex"        ON users."AspNetUsers" ("NormalizedUserName");

-- ---------- Perfil ----------

CREATE TABLE users.profiles (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id               UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    first_name            VARCHAR(100),
    last_name             VARCHAR(100),
    display_name          VARCHAR(100),
    avatar_url            TEXT,
    birth_date            DATE,
    gender                VARCHAR(20),
    cpf                   VARCHAR(14),

    preferred_language    VARCHAR(5) DEFAULT 'pt-BR',
    preferred_currency    VARCHAR(3) DEFAULT 'BRL',
    newsletter_subscribed BOOLEAN DEFAULT FALSE,

    accepted_terms_at     TIMESTAMPTZ,
    accepted_privacy_at   TIMESTAMPTZ,

    version               INT NOT NULL DEFAULT 1,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ,
    deleted_at            TIMESTAMPTZ,

    CONSTRAINT chk_profiles_cpf_format CHECK (cpf IS NULL OR cpf ~ '^\d{3}\.\d{3}\.\d{3}-\d{2}$')
);

CREATE UNIQUE INDEX ux_profiles_user_id ON users.profiles (user_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_profiles_cpf ON users.profiles (cpf) WHERE cpf IS NOT NULL AND deleted_at IS NULL;

CREATE TRIGGER trg_profiles_updated_at
    BEFORE UPDATE ON users.profiles
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Verificação de e-mail e reset de senha (token cifrado) ----------

CREATE TABLE users.email_verification_requests (
    id              UUID PRIMARY KEY,
    user_id         UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,
    attempt         BIGINT NOT NULL,
    protected_token TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL,
    expires_at      TIMESTAMPTZ NOT NULL,
    consumed_at     TIMESTAMPTZ,

    CONSTRAINT ck_email_verification_requests_attempt CHECK (attempt >= 1),
    CONSTRAINT ck_email_verification_requests_expiration CHECK (expires_at > created_at),
    CONSTRAINT ux_email_verification_requests_user_attempt UNIQUE (user_id, attempt)
);

CREATE INDEX ix_email_verification_requests_expires_at
    ON users.email_verification_requests (expires_at) WHERE consumed_at IS NULL;

CREATE TABLE users.password_reset_requests (
    id              UUID PRIMARY KEY,
    user_id         UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,
    protected_token TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL,
    expires_at      TIMESTAMPTZ NOT NULL,
    consumed_at     TIMESTAMPTZ,

    CONSTRAINT ck_password_reset_requests_expiration CHECK (expires_at > created_at)
);

CREATE INDEX ix_password_reset_requests_expires_at
    ON users.password_reset_requests (expires_at) WHERE consumed_at IS NULL;
CREATE INDEX ix_password_reset_requests_user_id
    ON users.password_reset_requests (user_id);

-- ---------- Endereços ----------

CREATE TABLE users.addresses (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id            UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    label              VARCHAR(50),
    recipient_name     VARCHAR(150),
    street             VARCHAR(255) NOT NULL,
    number             VARCHAR(20),
    complement         VARCHAR(100),
    neighborhood       VARCHAR(100),
    city               VARCHAR(100) NOT NULL,
    state              VARCHAR(2) NOT NULL,
    postal_code        VARCHAR(9) NOT NULL,
    country            VARCHAR(2) NOT NULL DEFAULT 'BR',

    latitude           DECIMAL(10, 8),
    longitude          DECIMAL(11, 8),
    ibge_code          VARCHAR(7),

    is_default         BOOLEAN DEFAULT FALSE,
    is_billing_address BOOLEAN DEFAULT FALSE,

    created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at         TIMESTAMPTZ,

    CONSTRAINT chk_addresses_postal_code CHECK (postal_code ~ '^\d{5}-?\d{3}$'),
    CONSTRAINT chk_addresses_state CHECK (state ~ '^[A-Z]{2}$')
);

CREATE INDEX idx_addresses_user_id ON users.addresses (user_id) WHERE deleted_at IS NULL;
-- Só um endereço padrão por usuário
CREATE UNIQUE INDEX uq_addresses_default_per_user
    ON users.addresses (user_id) WHERE is_default = TRUE AND deleted_at IS NULL;

CREATE TRIGGER trg_addresses_updated_at
    BEFORE UPDATE ON users.addresses
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Histórico de login ----------

CREATE TABLE users.login_history (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id        UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    login_provider VARCHAR(50) NOT NULL DEFAULT 'Local',
    ip_address     VARCHAR(45),
    user_agent     TEXT,
    country        VARCHAR(2),
    city           VARCHAR(100),
    device_type    VARCHAR(20),
    device_info    JSONB,
    success        BOOLEAN NOT NULL DEFAULT TRUE,
    failure_reason VARCHAR(100),

    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_login_history_user_id ON users.login_history (user_id);
CREATE INDEX idx_login_history_created_at ON users.login_history (created_at DESC);
CREATE INDEX idx_login_history_created_at_brin ON users.login_history USING BRIN (created_at);

-- ---------- Sessões (refresh token) ----------
-- Guarda só o SHA-256 do refresh token. previous_token_hash é aceito por
-- alguns segundos (janela de graça) para não deslogar abas concorrentes.
-- expires_at é deslizante; absolute_expires_at é o teto que nunca aumenta.

CREATE TABLE users.sessions (
    id                         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                    UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    refresh_token_hash         VARCHAR(128) NOT NULL,
    previous_token_hash        VARCHAR(128),
    previous_token_valid_until TIMESTAMPTZ,
    rotation_counter           INT NOT NULL DEFAULT 0,

    device_id                  VARCHAR(100),
    device_name                VARCHAR(100),
    device_type                VARCHAR(20),
    ip_address                 VARCHAR(45),
    country                    VARCHAR(2),
    city                       VARCHAR(100),

    expires_at                 TIMESTAMPTZ NOT NULL,
    absolute_expires_at        TIMESTAMPTZ NOT NULL,

    revoked_at                 TIMESTAMPTZ,
    revoked_reason             shared.session_revoked_reason,

    created_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_activity_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_sessions_absolute_ge_sliding CHECK (absolute_expires_at >= expires_at),
    CONSTRAINT chk_sessions_previous_pair CHECK (
        (previous_token_hash IS NULL AND previous_token_valid_until IS NULL)
        OR (previous_token_hash IS NOT NULL AND previous_token_valid_until IS NOT NULL)),
    CONSTRAINT chk_sessions_previous_differs CHECK (
        previous_token_hash IS NULL OR previous_token_hash <> refresh_token_hash),
    CONSTRAINT chk_sessions_rotation_counter CHECK (rotation_counter >= 0),
    CONSTRAINT chk_sessions_revoked_pair CHECK (
        (revoked_at IS NULL AND revoked_reason IS NULL)
        OR (revoked_at IS NOT NULL AND revoked_reason IS NOT NULL))
);

CREATE INDEX idx_sessions_user_id ON users.sessions (user_id) WHERE revoked_at IS NULL;
CREATE INDEX idx_sessions_expires ON users.sessions (expires_at) WHERE revoked_at IS NULL;
CREATE INDEX idx_sessions_absolute_expires ON users.sessions (absolute_expires_at) WHERE revoked_at IS NULL;
CREATE UNIQUE INDEX uq_sessions_refresh_token ON users.sessions (refresh_token_hash);
CREATE INDEX idx_sessions_previous_token
    ON users.sessions (previous_token_hash) WHERE previous_token_hash IS NOT NULL;

-- Histórico de hashes já rotacionados: se um deles aparecer de novo, é reuso
-- (token roubado) e a sessão inteira é revogada.
CREATE TABLE users.session_refresh_tokens (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id UUID NOT NULL REFERENCES users.sessions (id) ON DELETE CASCADE,
    token_hash VARCHAR(128) NOT NULL,
    rotated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_session_refresh_tokens_session_id ON users.session_refresh_tokens (session_id);
CREATE UNIQUE INDEX uq_session_refresh_tokens_hash ON users.session_refresh_tokens (token_hash);
CREATE INDEX idx_session_refresh_tokens_rotated_at ON users.session_refresh_tokens (rotated_at);

-- ---------- Desafios de 2FA (só o hash) ----------

CREATE TABLE users.mfa_challenges (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id        UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    challenge_hash VARCHAR(128) NOT NULL,
    device_id      VARCHAR(100),
    ip_address     VARCHAR(45),
    attempt_count  INT NOT NULL DEFAULT 0,

    expires_at     TIMESTAMPTZ NOT NULL,
    consumed_at    TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_mfa_challenges_attempts CHECK (attempt_count BETWEEN 0 AND 5),
    CONSTRAINT chk_mfa_challenges_expiry CHECK (expires_at > created_at)
);

CREATE UNIQUE INDEX uq_mfa_challenges_hash ON users.mfa_challenges (challenge_hash);
CREATE INDEX idx_mfa_challenges_expires ON users.mfa_challenges (expires_at) WHERE consumed_at IS NULL;
CREATE INDEX idx_mfa_challenges_user_id ON users.mfa_challenges (user_id) WHERE consumed_at IS NULL;

-- ---------- Notificações ----------

CREATE TABLE users.notifications (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id           UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    title             VARCHAR(200) NOT NULL,
    message           TEXT NOT NULL,
    notification_type VARCHAR(50) NOT NULL,
    reference_type    VARCHAR(50),
    reference_id      UUID,
    action_url        TEXT,
    read_at           TIMESTAMPTZ,

    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_notifications_user_id ON users.notifications (user_id);
CREATE INDEX idx_notifications_unread
    ON users.notifications (user_id, created_at DESC) WHERE read_at IS NULL;

CREATE TABLE users.notification_preferences (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id       UUID NOT NULL REFERENCES users."AspNetUsers" ("Id") ON DELETE CASCADE,

    email_enabled BOOLEAN DEFAULT TRUE,
    push_enabled  BOOLEAN DEFAULT TRUE,
    sms_enabled   BOOLEAN DEFAULT FALSE,
    order_updates BOOLEAN DEFAULT TRUE,
    promotions    BOOLEAN DEFAULT TRUE,
    price_drops   BOOLEAN DEFAULT TRUE,
    back_in_stock BOOLEAN DEFAULT TRUE,
    newsletter    BOOLEAN DEFAULT FALSE,

    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at    TIMESTAMPTZ
);

CREATE UNIQUE INDEX ux_notification_preferences_user_id ON users.notification_preferences (user_id);

CREATE TRIGGER trg_notification_prefs_updated_at
    BEFORE UPDATE ON users.notification_preferences
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views ----------

CREATE VIEW users.v_active_sessions AS
SELECT
    user_id,
    COUNT(*)                     AS active_sessions,
    MAX(last_activity_at)        AS last_activity,
    MIN(absolute_expires_at)     AS next_absolute_expiry,
    ARRAY_AGG(DISTINCT device_type) FILTER (WHERE device_type IS NOT NULL) AS device_types
FROM users.sessions
WHERE revoked_at IS NULL
  AND expires_at > NOW()
  AND absolute_expires_at > NOW()
GROUP BY user_id;

CREATE VIEW users.v_unread_notifications AS
SELECT
    user_id,
    COUNT(*)        AS unread_count,
    MIN(created_at) AS oldest_unread,
    MAX(created_at) AS newest_unread
FROM users.notifications
WHERE read_at IS NULL
GROUP BY user_id;

-- Se retornar linhas, alguém está usando refresh token roubado
CREATE VIEW users.v_token_reuse_incidents AS
SELECT
    s.user_id,
    s.id         AS session_id,
    s.device_name,
    s.device_type,
    s.ip_address,
    s.rotation_counter,
    s.created_at AS session_started_at,
    s.revoked_at
FROM users.sessions s
WHERE s.revoked_reason = 'TOKEN_REUSE'
  AND s.revoked_at > NOW() - INTERVAL '24 hours';


-- =============================================================================
-- PARTE 3: CATALOG
-- =============================================================================

CREATE TABLE catalog.categories (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    parent_id        UUID REFERENCES catalog.categories (id) ON DELETE SET NULL,

    path             TEXT,
    depth            INT NOT NULL DEFAULT 0,
    name             VARCHAR(100) NOT NULL,
    slug             VARCHAR(120) NOT NULL,
    description      TEXT,
    image_url        TEXT,

    meta_title       VARCHAR(70),
    meta_description VARCHAR(160),

    is_active        BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order       INT DEFAULT 0,
    version          INT NOT NULL DEFAULT 1,

    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at       TIMESTAMPTZ,

    CONSTRAINT chk_categories_name CHECK (char_length(trim(name)) > 0),
    CONSTRAINT chk_categories_no_self_parent CHECK (parent_id IS NULL OR parent_id <> id),
    CONSTRAINT chk_categories_depth CHECK (depth BETWEEN 0 AND 5)
);

CREATE TABLE catalog.brands (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name        VARCHAR(100) NOT NULL,
    slug        VARCHAR(120) NOT NULL,
    description TEXT,
    logo_url    TEXT,
    website_url TEXT,

    is_active   BOOLEAN NOT NULL DEFAULT TRUE,
    sort_order  INT DEFAULT 0,

    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at  TIMESTAMPTZ,

    CONSTRAINT chk_brands_name CHECK (char_length(trim(name)) > 0)
);

CREATE TABLE catalog.products (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_id         UUID REFERENCES catalog.categories (id) ON DELETE SET NULL,
    brand_id            UUID REFERENCES catalog.brands (id) ON DELETE SET NULL,

    sku                 VARCHAR(100) NOT NULL,
    slug                VARCHAR(200) NOT NULL,
    barcode             VARCHAR(50),

    name                VARCHAR(150) NOT NULL,
    short_description   VARCHAR(500),
    description         TEXT,

    price               DECIMAL(10, 2) NOT NULL,
    compare_at_price    DECIMAL(10, 2),
    cost_price          DECIMAL(10, 2),

    stock               INT NOT NULL DEFAULT 0,
    reserved_stock      INT NOT NULL DEFAULT 0,
    available_stock     INT GENERATED ALWAYS AS (stock - reserved_stock) STORED,
    low_stock_threshold INT NOT NULL DEFAULT 10,

    weight_grams        INT,
    height_cm           DECIMAL(6, 2),
    width_cm            DECIMAL(6, 2),
    length_cm           DECIMAL(6, 2),

    meta_title          VARCHAR(70),
    meta_description    VARCHAR(160),

    status              shared.product_status NOT NULL DEFAULT 'DRAFT',
    is_featured         BOOLEAN DEFAULT FALSE,
    is_digital          BOOLEAN DEFAULT FALSE,
    requires_shipping   BOOLEAN DEFAULT TRUE,

    attributes          JSONB DEFAULT '{}',
    tags                TEXT[],

    version             INT NOT NULL DEFAULT 1,
    published_at        TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at          TIMESTAMPTZ,

    CONSTRAINT chk_products_name CHECK (char_length(trim(name)) > 0),
    CONSTRAINT chk_products_price CHECK (price >= 0),
    CONSTRAINT chk_products_stock CHECK (stock >= 0),
    CONSTRAINT chk_products_reserved CHECK (reserved_stock >= 0),
    CONSTRAINT chk_products_reserved_within_stock CHECK (reserved_stock <= stock),
    CONSTRAINT chk_products_low_stock_threshold CHECK (low_stock_threshold >= 0),
    CONSTRAINT chk_products_compare_price CHECK (compare_at_price IS NULL OR compare_at_price > price)
);

CREATE TABLE catalog.product_images (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id    UUID NOT NULL REFERENCES catalog.products (id) ON DELETE CASCADE,

    url           TEXT NOT NULL,
    alt_text      VARCHAR(255),
    url_thumbnail TEXT,
    url_medium    TEXT,
    url_large     TEXT,

    is_primary    BOOLEAN DEFAULT FALSE,
    sort_order    INT DEFAULT 0,

    created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE catalog.stock_movements (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id     UUID NOT NULL REFERENCES catalog.products (id) ON DELETE CASCADE,

    movement_type  shared.stock_movement_type NOT NULL,
    quantity       INT NOT NULL,

    reference_type VARCHAR(50),
    reference_id   UUID,

    stock_before   INT NOT NULL,
    stock_after    INT NOT NULL,

    reason         TEXT,
    performed_by   UUID,

    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE catalog.stock_reservations (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id     UUID NOT NULL REFERENCES catalog.products (id) ON DELETE CASCADE,

    reference_type VARCHAR(50) NOT NULL,
    reference_id   UUID NOT NULL,
    quantity       INT NOT NULL CHECK (quantity > 0),

    expires_at     TIMESTAMPTZ NOT NULL,
    released_at    TIMESTAMPTZ,

    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_stock_reservation UNIQUE (product_id, reference_type, reference_id)
);

CREATE TABLE catalog.product_reviews (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    product_id           UUID NOT NULL REFERENCES catalog.products (id) ON DELETE CASCADE,
    user_id              UUID NOT NULL, -- ref. lógica: users."AspNetUsers"
    order_id             UUID,          -- ref. lógica: orders.orders

    rating               INT NOT NULL CHECK (rating BETWEEN 1 AND 5),
    title                VARCHAR(200),
    comment              TEXT,

    is_verified_purchase BOOLEAN DEFAULT FALSE,
    is_approved          BOOLEAN DEFAULT FALSE,

    seller_response      TEXT,
    seller_responded_at  TIMESTAMPTZ,

    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at           TIMESTAMPTZ
);

CREATE TABLE catalog.user_favorites (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id          UUID NOT NULL, -- ref. lógica: users."AspNetUsers"
    product_id       UUID NOT NULL REFERENCES catalog.products (id) ON DELETE CASCADE,

    product_snapshot JSONB,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_user_favorite_product UNIQUE (user_id, product_id)
);

-- ---------- Índices ----------

CREATE UNIQUE INDEX uq_categories_slug ON catalog.categories (slug) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX uq_categories_parent_name
    ON catalog.categories (parent_id, LOWER(name)) WHERE deleted_at IS NULL;
CREATE INDEX idx_categories_parent_id ON catalog.categories (parent_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_categories_path ON catalog.categories (path) WHERE deleted_at IS NULL;
CREATE INDEX idx_categories_name_trgm ON catalog.categories USING GIN (name gin_trgm_ops);

CREATE UNIQUE INDEX uq_brands_slug ON catalog.brands (slug) WHERE deleted_at IS NULL;
CREATE INDEX idx_brands_name ON catalog.brands (name) WHERE deleted_at IS NULL;
CREATE INDEX idx_brands_active ON catalog.brands (is_active) WHERE is_active = TRUE AND deleted_at IS NULL;

CREATE UNIQUE INDEX uq_products_slug ON catalog.products (slug) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX uq_products_sku ON catalog.products (sku) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_brand_id ON catalog.products (brand_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_category_id ON catalog.products (category_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_status ON catalog.products (status) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_active
    ON catalog.products (category_id, status) WHERE status = 'ACTIVE' AND deleted_at IS NULL;
CREATE INDEX idx_products_featured
    ON catalog.products (is_featured) WHERE is_featured = TRUE AND deleted_at IS NULL;
CREATE INDEX idx_products_price ON catalog.products (price) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_created_at ON catalog.products (created_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX idx_products_name_trgm ON catalog.products USING GIN (name gin_trgm_ops);
CREATE INDEX idx_products_tags ON catalog.products USING GIN (tags);
CREATE INDEX idx_products_attributes ON catalog.products USING GIN (attributes);
CREATE INDEX idx_products_low_stock
    ON catalog.products (available_stock)
    WHERE available_stock <= low_stock_threshold AND status = 'ACTIVE';

CREATE INDEX idx_product_images_product_id ON catalog.product_images (product_id);
CREATE UNIQUE INDEX uq_product_images_primary
    ON catalog.product_images (product_id) WHERE is_primary = TRUE;

CREATE INDEX idx_stock_movements_product_id ON catalog.stock_movements (product_id);
CREATE INDEX idx_stock_movements_created_at ON catalog.stock_movements (created_at DESC);
CREATE INDEX idx_stock_movements_created_at_brin ON catalog.stock_movements USING BRIN (created_at);

CREATE INDEX idx_stock_reservations_product_id
    ON catalog.stock_reservations (product_id) WHERE released_at IS NULL;
CREATE INDEX idx_stock_reservations_expires
    ON catalog.stock_reservations (expires_at) WHERE released_at IS NULL;

CREATE INDEX idx_product_reviews_product_id
    ON catalog.product_reviews (product_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_product_reviews_user_id ON catalog.product_reviews (user_id);
CREATE UNIQUE INDEX uq_product_reviews_user
    ON catalog.product_reviews (product_id, user_id) WHERE deleted_at IS NULL;
CREATE INDEX idx_product_reviews_rating
    ON catalog.product_reviews (product_id, rating) WHERE is_approved = TRUE AND deleted_at IS NULL;

CREATE INDEX idx_user_favorites_user_id ON catalog.user_favorites (user_id);
CREATE INDEX idx_user_favorites_product_id ON catalog.user_favorites (product_id);

-- ---------- Triggers ----------

CREATE TRIGGER trg_categories_updated_at
    BEFORE UPDATE ON catalog.categories
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_brands_updated_at
    BEFORE UPDATE ON catalog.brands
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_products_updated_at
    BEFORE UPDATE ON catalog.products
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_reviews_updated_at
    BEFORE UPDATE ON catalog.product_reviews
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views ----------

-- Atualizar com: REFRESH MATERIALIZED VIEW CONCURRENTLY catalog.mv_product_stats;
CREATE MATERIALIZED VIEW catalog.mv_product_stats AS
SELECT
    p.id AS product_id,
    p.name,
    p.price,
    p.stock,
    p.reserved_stock,
    p.available_stock,
    COALESCE(AVG(r.rating), 0)                AS avg_rating,
    COUNT(r.id)                               AS review_count,
    COUNT(r.id) FILTER (WHERE r.rating = 5)   AS five_star_count,
    COUNT(r.id) FILTER (WHERE r.rating = 4)   AS four_star_count,
    COUNT(r.id) FILTER (WHERE r.rating = 3)   AS three_star_count,
    COUNT(r.id) FILTER (WHERE r.rating = 2)   AS two_star_count,
    COUNT(r.id) FILTER (WHERE r.rating = 1)   AS one_star_count
FROM catalog.products p
LEFT JOIN catalog.product_reviews r
       ON r.product_id = p.id AND r.is_approved = TRUE AND r.deleted_at IS NULL
WHERE p.deleted_at IS NULL
GROUP BY p.id, p.name, p.price, p.stock, p.reserved_stock, p.available_stock;

CREATE UNIQUE INDEX idx_mv_product_stats_id ON catalog.mv_product_stats (product_id);


-- =============================================================================
-- PARTE 4: CART
-- =============================================================================

-- owner    = {"userId": "...", "sessionId": "..."}  (um dos dois é obrigatório)
-- discount = {"amount": 10.00, ...}
-- user_id, session_id e discount_amount são CALCULADOS a partir do JSON,
-- então nunca ficam diferentes dele (no EF Core, mapear como computed).
CREATE TABLE cart.carts (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner           JSONB NOT NULL,
    user_id         UUID GENERATED ALWAYS AS ((NULLIF(owner ->> 'userId', ''))::uuid) STORED,
    session_id      TEXT GENERATED ALWAYS AS (NULLIF(owner ->> 'sessionId', '')) STORED,

    coupon_id       UUID,        -- ref. lógica: coupons.coupons
    coupon_code     VARCHAR(50),
    discount        JSONB NOT NULL,
    discount_amount DECIMAL(10, 2) GENERATED ALWAYS AS (COALESCE((discount ->> 'amount')::numeric, 0)) STORED,

    status          shared.cart_status NOT NULL DEFAULT 'OPEN',
    ip_address      VARCHAR(45),
    user_agent      TEXT,

    version         INT NOT NULL DEFAULT 1,
    expires_at      TIMESTAMPTZ,
    converted_at    TIMESTAMPTZ,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_cart_owner CHECK (
        COALESCE(NULLIF(owner ->> 'userId', ''), NULLIF(owner ->> 'sessionId', '')) IS NOT NULL),
    CONSTRAINT chk_cart_discount_amount CHECK (COALESCE((discount ->> 'amount')::numeric, 0) >= 0)
);

CREATE TABLE cart.items (
    id                           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cart_id                      UUID NOT NULL REFERENCES cart.carts (id) ON DELETE CASCADE,
    product_id                   UUID NOT NULL, -- ref. lógica: catalog.products

    snapshot                     JSONB NOT NULL,
    quantity                     INT NOT NULL,
    unit_price                   DECIMAL(10, 2) NOT NULL,

    current_price                DECIMAL(10, 2),
    price_changed_at             TIMESTAMPTZ,
    last_applied_product_version INT,

    stock_reserved               BOOLEAN NOT NULL DEFAULT FALSE,
    stock_reservation_id         UUID, -- ref. lógica: catalog.stock_reservations

    added_at                     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at                   TIMESTAMPTZ,
    removed_at                   TIMESTAMPTZ,

    CONSTRAINT chk_cart_items_quantity CHECK (quantity > 0),
    CONSTRAINT chk_cart_items_unit_price CHECK (unit_price >= 0),
    CONSTRAINT chk_cart_items_current_price CHECK (current_price IS NULL OR current_price >= 0),
    CONSTRAINT chk_cart_items_product_version CHECK (
        last_applied_product_version IS NULL OR last_applied_product_version > 0)
);

CREATE TABLE cart.activity_log (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    cart_id         UUID NOT NULL REFERENCES cart.carts (id) ON DELETE CASCADE,

    action          VARCHAR(50) NOT NULL,
    product_id      UUID, -- ref. lógica: catalog.products
    quantity_before INT,
    quantity_after  INT,
    metadata        JSONB,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE cart.saved_carts (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    UUID NOT NULL, -- ref. lógica: users."AspNetUsers"

    name       VARCHAR(100) NOT NULL DEFAULT 'Meu Carrinho Salvo',
    items      JSONB NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Índices ----------

-- Um carrinho aberto por usuário e por sessão anônima
CREATE UNIQUE INDEX uq_carts_user_open
    ON cart.carts (user_id) WHERE user_id IS NOT NULL AND status = 'OPEN';
CREATE UNIQUE INDEX uq_carts_session_open
    ON cart.carts (session_id) WHERE session_id IS NOT NULL AND status = 'OPEN';
CREATE INDEX idx_carts_status ON cart.carts (status);
CREATE INDEX idx_carts_expires_at ON cart.carts (expires_at) WHERE status = 'OPEN';
CREATE INDEX idx_carts_abandoned ON cart.carts (updated_at) WHERE status = 'OPEN';

-- Um produto só aparece uma vez entre os itens ATIVOS. Itens removidos
-- (removed_at preenchido) não bloqueiam adicionar o produto de novo.
CREATE UNIQUE INDEX uq_cart_items_active_product
    ON cart.items (cart_id, product_id) WHERE removed_at IS NULL;
CREATE INDEX idx_cart_items_cart_id ON cart.items (cart_id) WHERE removed_at IS NULL;
CREATE INDEX idx_cart_items_product_id ON cart.items (product_id);
CREATE INDEX idx_cart_items_price_changed
    ON cart.items (cart_id) WHERE price_changed_at IS NOT NULL AND removed_at IS NULL;

CREATE INDEX idx_cart_activity_cart_id ON cart.activity_log (cart_id);
CREATE INDEX idx_saved_carts_user_id ON cart.saved_carts (user_id);

-- ---------- Triggers ----------

CREATE TRIGGER trg_carts_updated_at
    BEFORE UPDATE ON cart.carts
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_cart_items_updated_at
    BEFORE UPDATE ON cart.items
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_saved_carts_updated_at
    BEFORE UPDATE ON cart.saved_carts
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views e funções ----------

CREATE VIEW cart.v_active_carts AS
SELECT
    c.id,
    c.user_id,
    c.session_id,
    c.coupon_code,
    c.discount_amount,
    c.status,
    c.created_at,
    c.updated_at,
    COUNT(ci.id)                                   AS item_count,
    COALESCE(SUM(ci.quantity), 0)                  AS total_items,
    COALESCE(SUM(ci.unit_price * ci.quantity), 0)  AS subtotal
FROM cart.carts c
LEFT JOIN cart.items ci ON ci.cart_id = c.id AND ci.removed_at IS NULL
WHERE c.status = 'OPEN'
GROUP BY c.id;

CREATE VIEW cart.v_abandoned_carts AS
SELECT
    c.id,
    c.user_id,
    c.session_id,
    c.updated_at,
    NOW() - c.updated_at                           AS time_since_update,
    COUNT(ci.id)                                   AS item_count,
    COALESCE(SUM(ci.unit_price * ci.quantity), 0)  AS cart_value
FROM cart.carts c
LEFT JOIN cart.items ci ON ci.cart_id = c.id AND ci.removed_at IS NULL
WHERE c.status = 'OPEN'
  AND c.updated_at < NOW() - INTERVAL '1 hour'
GROUP BY c.id;

CREATE OR REPLACE FUNCTION cart.calculate_cart_totals(p_cart_id UUID)
RETURNS TABLE (item_count INT, subtotal DECIMAL(10, 2), total_items INT) AS $$
BEGIN
    RETURN QUERY
    SELECT
        COUNT(*)::INT,
        COALESCE(SUM(ci.unit_price * ci.quantity), 0)::DECIMAL(10, 2),
        COALESCE(SUM(ci.quantity), 0)::INT
    FROM cart.items ci
    WHERE ci.cart_id = p_cart_id
      AND ci.removed_at IS NULL;
END;
$$ LANGUAGE plpgsql;


-- =============================================================================
-- PARTE 5: ORDERS
-- =============================================================================

-- Número do pedido no formato 2026-000001
CREATE SEQUENCE IF NOT EXISTS orders.order_number_seq START 1;

CREATE OR REPLACE FUNCTION orders.generate_order_number()
RETURNS TEXT AS $$
BEGIN
    RETURN TO_CHAR(NOW(), 'YYYY') || '-' || LPAD(nextval('orders.order_number_seq')::TEXT, 6, '0');
END;
$$ LANGUAGE plpgsql;

CREATE TABLE orders.orders (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_number          VARCHAR(20) UNIQUE NOT NULL DEFAULT orders.generate_order_number(),

    user_id               UUID NOT NULL, -- ref. lógica: users."AspNetUsers"
    cart_id               UUID,          -- ref. lógica: cart.carts
    coupon_id             UUID,          -- ref. lógica: coupons.coupons

    -- Evita pedido duplicado quando o cliente reenvia a mesma requisição
    idempotency_key       VARCHAR(100),

    subtotal              DECIMAL(10, 2) NOT NULL CHECK (subtotal >= 0),
    discount_amount       DECIMAL(10, 2) NOT NULL DEFAULT 0,
    shipping_amount       DECIMAL(10, 2) NOT NULL DEFAULT 0,
    tax_amount            DECIMAL(10, 2) NOT NULL DEFAULT 0,
    total                 DECIMAL(10, 2) NOT NULL CHECK (total >= 0),

    coupon_snapshot       JSONB,
    status                shared.order_status NOT NULL DEFAULT 'PENDING',

    shipping_address      JSONB NOT NULL,
    billing_address       JSONB,

    shipping_method       shared.shipping_method NOT NULL DEFAULT 'STANDARD',
    shipping_carrier      VARCHAR(100),
    tracking_code         VARCHAR(100),
    tracking_url          TEXT,
    estimated_delivery_at TIMESTAMPTZ,

    payment_method        shared.payment_method_type NOT NULL,

    cancellation_reason   shared.cancellation_reason,
    cancellation_notes    TEXT,
    cancelled_by          UUID,

    customer_notes        TEXT,
    internal_notes        TEXT,

    version               INT NOT NULL DEFAULT 1,

    paid_at               TIMESTAMPTZ,
    shipped_at            TIMESTAMPTZ,
    delivered_at          TIMESTAMPTZ,
    cancelled_at          TIMESTAMPTZ,
    refunded_at           TIMESTAMPTZ,

    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_orders_discount CHECK (discount_amount >= 0 AND discount_amount <= subtotal),
    CONSTRAINT chk_orders_shipping_nonnegative CHECK (shipping_amount >= 0),
    CONSTRAINT chk_orders_tax_nonnegative CHECK (tax_amount >= 0),
    CONSTRAINT chk_orders_total_consistency CHECK (
        total = subtotal - discount_amount + shipping_amount + tax_amount)
);

CREATE TABLE orders.items (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id         UUID NOT NULL REFERENCES orders.orders (id) ON DELETE CASCADE,
    product_id       UUID NOT NULL, -- ref. lógica: catalog.products

    product_snapshot JSONB NOT NULL,
    unit_price       DECIMAL(10, 2) NOT NULL CHECK (unit_price >= 0),
    quantity         INT NOT NULL CHECK (quantity > 0),
    discount_amount  DECIMAL(10, 2) NOT NULL DEFAULT 0,
    subtotal         DECIMAL(10, 2) NOT NULL CHECK (subtotal >= 0),

    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_order_items_discount CHECK (
        discount_amount >= 0 AND discount_amount <= unit_price * quantity),
    CONSTRAINT chk_order_items_subtotal_consistency CHECK (
        subtotal = unit_price * quantity - discount_amount)
);

CREATE TABLE orders.status_history (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id    UUID NOT NULL REFERENCES orders.orders (id) ON DELETE CASCADE,

    from_status shared.order_status,
    to_status   shared.order_status NOT NULL,

    reason      TEXT,
    changed_by  UUID,
    metadata    JSONB,

    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE orders.tracking_events (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id          UUID NOT NULL REFERENCES orders.orders (id) ON DELETE CASCADE,

    event_code        VARCHAR(50) NOT NULL,
    event_description TEXT NOT NULL,
    location          VARCHAR(200),
    city              VARCHAR(100),
    state             VARCHAR(2),

    occurred_at       TIMESTAMPTZ NOT NULL,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_tracking_event UNIQUE (order_id, event_code, occurred_at)
);

CREATE TABLE orders.invoices (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id       UUID NOT NULL REFERENCES orders.orders (id) ON DELETE CASCADE,

    invoice_number VARCHAR(50) NOT NULL,
    invoice_key    VARCHAR(50),
    invoice_series VARCHAR(10),

    pdf_url        TEXT,
    xml_url        TEXT,

    issued_at      TIMESTAMPTZ NOT NULL,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE orders.refunds (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id          UUID NOT NULL REFERENCES orders.orders (id) ON DELETE CASCADE,
    idempotency_key   VARCHAR(100) NOT NULL,

    amount            DECIMAL(10, 2) NOT NULL CHECK (amount > 0),
    reason            TEXT NOT NULL,
    refund_method     VARCHAR(50),

    payment_id        UUID, -- ref. lógica: payments.payments
    gateway_refund_id VARCHAR(100),
    status            shared.refund_status NOT NULL DEFAULT 'PENDING',

    processed_at      TIMESTAMPTZ,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_order_refund_idempotency UNIQUE (order_id, idempotency_key)
);

-- ---------- Índices ----------

CREATE INDEX idx_orders_user_id ON orders.orders (user_id);
CREATE INDEX idx_orders_status ON orders.orders (status);
CREATE INDEX idx_orders_created_at ON orders.orders (created_at DESC);
CREATE INDEX idx_orders_tracking_code ON orders.orders (tracking_code) WHERE tracking_code IS NOT NULL;
CREATE INDEX idx_orders_user_status ON orders.orders (user_id, status);
CREATE INDEX idx_orders_pending ON orders.orders (created_at) WHERE status = 'PENDING';
CREATE UNIQUE INDEX uq_orders_idempotency_key
    ON orders.orders (user_id, idempotency_key) WHERE idempotency_key IS NOT NULL;

CREATE INDEX idx_order_items_order_id ON orders.items (order_id);
CREATE INDEX idx_order_items_product_id ON orders.items (product_id);
CREATE INDEX idx_order_status_history_order_id ON orders.status_history (order_id);
CREATE INDEX idx_tracking_events_order_id ON orders.tracking_events (order_id);
CREATE INDEX idx_order_invoices_order_id ON orders.invoices (order_id);
CREATE UNIQUE INDEX uq_order_invoices_number ON orders.invoices (invoice_number);
CREATE INDEX idx_order_refunds_order_id ON orders.refunds (order_id);

-- ---------- Triggers ----------

CREATE TRIGGER trg_orders_updated_at
    BEFORE UPDATE ON orders.orders
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views ----------

CREATE VIEW orders.v_user_order_summary AS
SELECT
    user_id,
    COUNT(*)                                      AS total_orders,
    COUNT(*) FILTER (WHERE status = 'DELIVERED')  AS completed_orders,
    COUNT(*) FILTER (WHERE status = 'CANCELLED')  AS cancelled_orders,
    SUM(total)                                    AS total_spent,
    AVG(total)                                    AS avg_order_value,
    MAX(created_at)                               AS last_order_at
FROM orders.orders
GROUP BY user_id;

CREATE VIEW orders.v_orders_pending_action AS
SELECT
    o.*,
    CASE
        WHEN o.status = 'PENDING' AND o.created_at < NOW() - INTERVAL '30 minutes' THEN 'PAYMENT_TIMEOUT_RISK'
        WHEN o.status = 'PAID'    AND o.created_at < NOW() - INTERVAL '2 hours'    THEN 'NEEDS_PREPARATION'
        WHEN o.status = 'SHIPPED' AND o.shipped_at < NOW() - INTERVAL '7 days'     THEN 'DELIVERY_DELAYED'
        ELSE 'OK'
    END AS alert_status
FROM orders.orders o
WHERE o.status NOT IN ('DELIVERED', 'CANCELLED', 'REFUNDED');


-- =============================================================================
-- PARTE 6: PAYMENTS
-- =============================================================================

-- Métodos salvos: só o token do gateway, nunca o número do cartão
CREATE TABLE payments.user_methods (
    id                        UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                   UUID NOT NULL, -- ref. lógica: users."AspNetUsers"

    gateway_customer_id       VARCHAR(100),
    gateway_payment_method_id VARCHAR(100) NOT NULL,
    gateway_name              VARCHAR(50) NOT NULL,

    method_type               shared.payment_method_type NOT NULL,

    card_brand                shared.card_brand,
    card_last_four            VARCHAR(4),
    card_holder_name          VARCHAR(150),
    card_expiration_month     VARCHAR(2),
    card_expiration_year      VARCHAR(4),

    wallet_type               VARCHAR(50),
    wallet_email              VARCHAR(255),

    is_default                BOOLEAN DEFAULT FALSE,
    is_valid                  BOOLEAN DEFAULT TRUE,

    version                   INT NOT NULL DEFAULT 1,
    last_used_at              TIMESTAMPTZ,

    created_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at                TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at                TIMESTAMPTZ,

    CONSTRAINT chk_card_data CHECK (
        method_type NOT IN ('CREDIT_CARD', 'DEBIT_CARD')
        OR (card_last_four IS NOT NULL AND card_brand IS NOT NULL))
);

CREATE TABLE payments.payments (
    id                         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    order_id                   UUID NOT NULL, -- ref. lógica: orders.orders
    user_id                    UUID NOT NULL, -- ref. lógica: users."AspNetUsers"

    idempotency_key            VARCHAR(100) UNIQUE NOT NULL,

    amount                     DECIMAL(10, 2) NOT NULL CHECK (amount > 0),
    currency                   VARCHAR(3) NOT NULL DEFAULT 'BRL',
    fee_amount                 DECIMAL(10, 2) NOT NULL DEFAULT 0,
    net_amount                 DECIMAL(10, 2) GENERATED ALWAYS AS (amount - fee_amount) STORED,

    payment_method_type        shared.payment_method_type NOT NULL,
    saved_payment_method_id    UUID REFERENCES payments.user_methods (id) ON DELETE SET NULL,
    payment_method_snapshot    JSONB,

    installments               INT NOT NULL DEFAULT 1 CHECK (installments BETWEEN 1 AND 24),
    installment_amount         DECIMAL(10, 2) GENERATED ALWAYS AS (ROUND(amount / installments, 2)) STORED,

    gateway_name               VARCHAR(50) NOT NULL,
    gateway_transaction_id     VARCHAR(100),
    gateway_authorization_code VARCHAR(50),
    gateway_response           JSONB,

    pix_qr_code                TEXT,
    pix_qr_code_url            TEXT,
    pix_expiration_at          TIMESTAMPTZ,

    boleto_url                 TEXT,
    boleto_barcode             VARCHAR(50),
    boleto_expiration_at       TIMESTAMPTZ,

    status                     shared.payment_status NOT NULL DEFAULT 'PENDING',

    fraud_score                DECIMAL(5, 2),
    fraud_analysis             JSONB,

    error_code                 VARCHAR(50),
    error_message              TEXT,

    version                    INT NOT NULL DEFAULT 1,

    authorized_at              TIMESTAMPTZ,
    captured_at                TIMESTAMPTZ,
    failed_at                  TIMESTAMPTZ,
    cancelled_at               TIMESTAMPTZ,
    refunded_at                TIMESTAMPTZ,
    expires_at                 TIMESTAMPTZ,

    created_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_payments_fee CHECK (fee_amount >= 0 AND fee_amount <= amount),
    CONSTRAINT chk_payments_fraud_score CHECK (fraud_score IS NULL OR fraud_score BETWEEN 0 AND 100)
);

CREATE TABLE payments.transactions (
    id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id             UUID NOT NULL REFERENCES payments.payments (id) ON DELETE CASCADE,

    transaction_type       shared.transaction_type NOT NULL,
    amount                 DECIMAL(10, 2) NOT NULL,

    gateway_transaction_id VARCHAR(100),
    gateway_response       JSONB,

    success                BOOLEAN NOT NULL,
    error_code             VARCHAR(50),
    error_message          TEXT,

    created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE payments.refunds (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id        UUID NOT NULL REFERENCES payments.payments (id) ON DELETE CASCADE,

    idempotency_key   VARCHAR(100) UNIQUE NOT NULL,
    amount            DECIMAL(10, 2) NOT NULL CHECK (amount > 0),
    reason            TEXT NOT NULL,

    gateway_refund_id VARCHAR(100),
    gateway_response  JSONB,

    status            shared.refund_status NOT NULL DEFAULT 'PENDING',
    order_refund_id   UUID, -- ref. lógica: orders.refunds

    processed_at      TIMESTAMPTZ,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE payments.chargebacks (
    id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id            UUID NOT NULL REFERENCES payments.payments (id) ON DELETE CASCADE,

    gateway_name          VARCHAR(50) NOT NULL,
    gateway_chargeback_id VARCHAR(100) NOT NULL,
    reason_code           VARCHAR(50),
    reason_description    TEXT,
    amount                DECIMAL(10, 2) NOT NULL,

    evidence_submitted    BOOLEAN DEFAULT FALSE,
    evidence_due_at       TIMESTAMPTZ,

    status                shared.chargeback_status NOT NULL DEFAULT 'OPEN',
    result                VARCHAR(50),

    opened_at             TIMESTAMPTZ NOT NULL,
    resolved_at           TIMESTAMPTZ,
    created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Webhooks recebidos do gateway (servidor-a-servidor, autenticado por HMAC)
CREATE TABLE payments.webhooks (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    gateway_name      VARCHAR(50) NOT NULL,
    provider_event_id VARCHAR(200) NOT NULL,
    event_type        VARCHAR(100) NOT NULL,

    payload           JSONB NOT NULL,
    headers           JSONB,

    processed         BOOLEAN DEFAULT FALSE,
    processed_at      TIMESTAMPTZ,
    error_message     TEXT,

    payment_id        UUID REFERENCES payments.payments (id) ON DELETE SET NULL,

    received_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ---------- Índices ----------

CREATE INDEX idx_user_methods_user_id ON payments.user_methods (user_id) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX uq_user_methods_default
    ON payments.user_methods (user_id) WHERE is_default = TRUE AND deleted_at IS NULL;
CREATE UNIQUE INDEX uq_user_methods_gateway
    ON payments.user_methods (gateway_name, gateway_payment_method_id) WHERE deleted_at IS NULL;

CREATE INDEX idx_payments_order_id ON payments.payments (order_id);
CREATE INDEX idx_payments_user_id ON payments.payments (user_id);
CREATE INDEX idx_payments_status ON payments.payments (status);
CREATE INDEX idx_payments_created_at ON payments.payments (created_at DESC);
CREATE INDEX idx_payments_gateway ON payments.payments (gateway_name, gateway_transaction_id);
CREATE INDEX idx_payments_pending ON payments.payments (created_at) WHERE status = 'PENDING';
CREATE INDEX idx_payments_pix_expiring
    ON payments.payments (pix_expiration_at) WHERE payment_method_type = 'PIX' AND status = 'PENDING';
CREATE INDEX idx_payments_boleto_expiring
    ON payments.payments (boleto_expiration_at) WHERE payment_method_type = 'BOLETO' AND status = 'PENDING';

CREATE INDEX idx_payment_transactions_payment_id ON payments.transactions (payment_id);
CREATE INDEX idx_payment_refunds_payment_id ON payments.refunds (payment_id);
CREATE INDEX idx_payment_chargebacks_payment_id ON payments.chargebacks (payment_id);
CREATE UNIQUE INDEX uq_payment_chargebacks_gateway
    ON payments.chargebacks (gateway_name, gateway_chargeback_id);
CREATE INDEX idx_payment_chargebacks_evidence_due
    ON payments.chargebacks (evidence_due_at) WHERE status = 'OPEN';
CREATE INDEX idx_payment_webhooks_unprocessed ON payments.webhooks (received_at) WHERE processed = FALSE;
CREATE UNIQUE INDEX uq_payment_webhooks_provider_event
    ON payments.webhooks (gateway_name, provider_event_id);
CREATE INDEX idx_payment_webhooks_received_at_brin ON payments.webhooks USING BRIN (received_at);

-- ---------- Triggers ----------

CREATE TRIGGER trg_user_methods_updated_at
    BEFORE UPDATE ON payments.user_methods
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

CREATE TRIGGER trg_payments_updated_at
    BEFORE UPDATE ON payments.payments
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views ----------

CREATE VIEW payments.v_expiring_payments AS
SELECT
    p.*,
    CASE p.payment_method_type
        WHEN 'PIX'    THEN p.pix_expiration_at
        WHEN 'BOLETO' THEN p.boleto_expiration_at
        ELSE p.expires_at
    END AS expiration_date,
    CASE p.payment_method_type
        WHEN 'PIX'    THEN p.pix_expiration_at - NOW()
        WHEN 'BOLETO' THEN p.boleto_expiration_at - NOW()
        ELSE p.expires_at - NOW()
    END AS time_until_expiration
FROM payments.payments p
WHERE p.status = 'PENDING'
  AND (   (p.payment_method_type = 'PIX'    AND p.pix_expiration_at IS NOT NULL)
       OR (p.payment_method_type = 'BOLETO' AND p.boleto_expiration_at IS NOT NULL)
       OR p.expires_at IS NOT NULL);

CREATE VIEW payments.v_payment_metrics AS
SELECT
    DATE_TRUNC('day', created_at)                          AS date,
    payment_method_type,
    gateway_name,
    COUNT(*)                                               AS total_payments,
    COUNT(*) FILTER (WHERE status = 'CAPTURED')            AS successful_payments,
    COUNT(*) FILTER (WHERE status = 'FAILED')              AS failed_payments,
    SUM(amount) FILTER (WHERE status = 'CAPTURED')         AS total_captured,
    AVG(amount) FILTER (WHERE status = 'CAPTURED')         AS avg_payment_amount
FROM payments.payments
GROUP BY DATE_TRUNC('day', created_at), payment_method_type, gateway_name;


-- =============================================================================
-- PARTE 7: COUPONS
-- =============================================================================

CREATE TABLE coupons.coupons (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    code                CITEXT NOT NULL, -- CITEXT = ignora maiúsc./minúsc.
    name                VARCHAR(100) NOT NULL,
    description         TEXT,

    discount_type       shared.coupon_type NOT NULL,
    discount_value      DECIMAL(10, 2) NOT NULL CHECK (discount_value > 0),
    max_discount_amount DECIMAL(10, 2),

    scope               shared.coupon_scope NOT NULL DEFAULT 'ALL',

    min_purchase_amount DECIMAL(10, 2) DEFAULT 0,
    min_items_quantity  INT DEFAULT 1,

    buy_quantity        INT, -- BUY_X_GET_Y
    get_quantity        INT, -- BUY_X_GET_Y

    valid_from          TIMESTAMPTZ NOT NULL,
    valid_until         TIMESTAMPTZ NOT NULL,

    max_uses            INT,
    current_uses        INT NOT NULL DEFAULT 0,
    reserved_uses       INT NOT NULL DEFAULT 0, -- cupons em carrinhos ainda não pagos
    max_uses_per_user   INT DEFAULT 1,

    is_stackable        BOOLEAN DEFAULT FALSE,
    status              shared.coupon_status NOT NULL DEFAULT 'DRAFT',

    created_by          UUID, -- ref. lógica: users."AspNetUsers"
    metadata            JSONB DEFAULT '{}',

    version             INT NOT NULL DEFAULT 1,

    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    deleted_at          TIMESTAMPTZ,

    CONSTRAINT chk_coupon_code_format CHECK (char_length(code) BETWEEN 3 AND 50),
    CONSTRAINT chk_coupon_percentage CHECK (discount_type <> 'PERCENTAGE' OR discount_value <= 100),
    CONSTRAINT chk_coupon_validity CHECK (valid_until > valid_from),
    CONSTRAINT chk_coupon_max_uses CHECK (max_uses IS NULL OR max_uses > 0),
    CONSTRAINT chk_coupons_reserved_nonnegative CHECK (reserved_uses >= 0),
    CONSTRAINT chk_coupons_uses_within_max CHECK (
        max_uses IS NULL OR current_uses + reserved_uses <= max_uses),
    CONSTRAINT chk_coupon_buy_get CHECK (
        discount_type <> 'BUY_X_GET_Y'
        OR (buy_quantity > 0 AND get_quantity > 0))
);

CREATE TABLE coupons.eligible_categories (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id   UUID NOT NULL REFERENCES coupons.coupons (id) ON DELETE CASCADE,
    category_id UUID NOT NULL, -- ref. lógica: catalog.categories
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_coupon_category UNIQUE (coupon_id, category_id)
);

CREATE TABLE coupons.eligible_products (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id  UUID NOT NULL REFERENCES coupons.coupons (id) ON DELETE CASCADE,
    product_id UUID NOT NULL, -- ref. lógica: catalog.products
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_coupon_product UNIQUE (coupon_id, product_id)
);

CREATE TABLE coupons.eligible_users (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id  UUID NOT NULL REFERENCES coupons.coupons (id) ON DELETE CASCADE,
    user_id    UUID NOT NULL, -- ref. lógica: users."AspNetUsers"
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_coupon_user UNIQUE (coupon_id, user_id)
);

CREATE TABLE coupons.usages (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id       UUID NOT NULL REFERENCES coupons.coupons (id) ON DELETE CASCADE,
    user_id         UUID,          -- ref. lógica: users."AspNetUsers"
    order_id        UUID NOT NULL, -- ref. lógica: orders.orders

    discount_amount DECIMAL(10, 2) NOT NULL CHECK (discount_amount >= 0),
    order_subtotal  DECIMAL(10, 2) NOT NULL,

    used_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_coupon_usage_order UNIQUE (order_id)
);

CREATE TABLE coupons.reservations (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    coupon_id       UUID NOT NULL REFERENCES coupons.coupons (id) ON DELETE CASCADE,
    cart_id         UUID NOT NULL, -- ref. lógica: cart.carts
    user_id         UUID,          -- ref. lógica: users."AspNetUsers"

    discount_amount DECIMAL(10, 2) NOT NULL,

    expires_at      TIMESTAMPTZ NOT NULL,
    released_at     TIMESTAMPTZ,
    converted_at    TIMESTAMPTZ,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT uq_coupon_reservation UNIQUE (coupon_id, cart_id)
);

-- ---------- Índices ----------
CREATE UNIQUE INDEX uq_coupons_code ON coupons.coupons (code) WHERE deleted_at IS NULL;

CREATE INDEX idx_coupons_status ON coupons.coupons (status) WHERE deleted_at IS NULL;
CREATE INDEX idx_coupons_valid_period ON coupons.coupons (valid_from, valid_until) WHERE deleted_at IS NULL;
CREATE INDEX idx_coupons_expiring
    ON coupons.coupons (valid_until) WHERE status = 'ACTIVE' AND deleted_at IS NULL;

CREATE INDEX idx_coupon_categories_coupon_id ON coupons.eligible_categories (coupon_id);
CREATE INDEX idx_coupon_products_coupon_id ON coupons.eligible_products (coupon_id);
CREATE INDEX idx_coupon_users_coupon_id ON coupons.eligible_users (coupon_id);

CREATE INDEX idx_coupon_usages_coupon_id ON coupons.usages (coupon_id);
CREATE INDEX idx_coupon_usages_user_id ON coupons.usages (user_id) WHERE user_id IS NOT NULL;

CREATE INDEX idx_coupon_reservations_coupon_id
    ON coupons.reservations (coupon_id) WHERE released_at IS NULL AND converted_at IS NULL;
CREATE INDEX idx_coupon_reservations_cart_id ON coupons.reservations (cart_id);
CREATE INDEX idx_coupon_reservations_expires
    ON coupons.reservations (expires_at) WHERE released_at IS NULL AND converted_at IS NULL;

-- ---------- Triggers ----------

CREATE TRIGGER trg_coupons_updated_at
    BEFORE UPDATE ON coupons.coupons
    FOR EACH ROW EXECUTE FUNCTION shared.trigger_set_timestamp();

-- ---------- Views ----------

-- Usos reservados também contam: o cupom só está disponível se sobrar vaga
CREATE VIEW coupons.v_active_coupons AS
SELECT
    c.*,
    c.max_uses - c.current_uses - c.reserved_uses AS remaining_uses,
    CASE WHEN c.max_uses IS NOT NULL
         THEN ROUND((c.current_uses::DECIMAL / c.max_uses) * 100, 2)
    END AS usage_percentage
FROM coupons.coupons c
WHERE c.status = 'ACTIVE'
  AND c.deleted_at IS NULL
  AND NOW() BETWEEN c.valid_from AND c.valid_until
  AND (c.max_uses IS NULL OR c.current_uses + c.reserved_uses < c.max_uses);

CREATE VIEW coupons.v_coupon_metrics AS
SELECT
    c.id,
    c.code,
    c.name,
    c.discount_type,
    c.discount_value,
    c.status,
    c.current_uses,
    c.max_uses,
    COALESCE(SUM(cu.discount_amount), 0) AS total_discount_given,
    COALESCE(SUM(cu.order_subtotal), 0)  AS total_order_value,
    COUNT(DISTINCT cu.user_id)           AS unique_users,
    AVG(cu.discount_amount)              AS avg_discount_per_use,
    MIN(cu.used_at)                      AS first_used_at,
    MAX(cu.used_at)                      AS last_used_at
FROM coupons.coupons c
LEFT JOIN coupons.usages cu ON cu.coupon_id = c.id
WHERE c.deleted_at IS NULL
GROUP BY c.id, c.code, c.name, c.discount_type, c.discount_value, c.status, c.current_uses, c.max_uses;

-- ---------- Validação de cupom ----------
-- Retorna se o cupom pode ser usado e o desconto sobre o subtotal.
--   - FREE_SHIPPING e BUY_X_GET_Y retornam desconto 0 aqui: o frete e os itens
--     grátis são calculados pela aplicação.
--   - Escopo CATEGORIES, PRODUCTS e FIRST_PURCHASE depende de outros módulos
--     e é validado pela aplicação.
CREATE OR REPLACE FUNCTION coupons.validate_coupon_usage(
    p_coupon_id           UUID,
    p_user_id             UUID,
    p_cart_subtotal       DECIMAL,
    p_cart_items_quantity INT DEFAULT NULL
)
RETURNS TABLE (
    is_valid        BOOLEAN,
    error_code      VARCHAR(50),
    error_message   TEXT,
    discount_amount DECIMAL(10, 2)
) AS $$
DECLARE
    v_coupon     coupons.coupons%ROWTYPE;
    v_user_uses  INT;
    v_discount   DECIMAL(10, 2);
BEGIN
    SELECT * INTO v_coupon
    FROM coupons.coupons c
    WHERE c.id = p_coupon_id AND c.deleted_at IS NULL;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, 'COUPON_NOT_FOUND'::VARCHAR(50), 'Cupom não encontrado'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF v_coupon.status <> 'ACTIVE' THEN
        RETURN QUERY SELECT FALSE, 'COUPON_INACTIVE'::VARCHAR(50), 'Cupom inativo'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF NOW() < v_coupon.valid_from THEN
        RETURN QUERY SELECT FALSE, 'COUPON_NOT_STARTED'::VARCHAR(50), 'Cupom ainda não está válido'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF NOW() > v_coupon.valid_until THEN
        RETURN QUERY SELECT FALSE, 'COUPON_EXPIRED'::VARCHAR(50), 'Cupom expirado'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    -- Reservas (carrinhos ainda não pagos) contam como uso
    IF v_coupon.max_uses IS NOT NULL
       AND v_coupon.current_uses + v_coupon.reserved_uses >= v_coupon.max_uses THEN
        RETURN QUERY SELECT FALSE, 'COUPON_LIMIT_REACHED'::VARCHAR(50), 'Limite de uso do cupom atingido'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF p_cart_subtotal < COALESCE(v_coupon.min_purchase_amount, 0) THEN
        RETURN QUERY SELECT FALSE, 'MIN_PURCHASE_NOT_MET'::VARCHAR(50),
            FORMAT('Compra mínima de R$ %s não atingida', v_coupon.min_purchase_amount)::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF p_cart_items_quantity IS NOT NULL
       AND p_cart_items_quantity < COALESCE(v_coupon.min_items_quantity, 1) THEN
        RETURN QUERY SELECT FALSE, 'MIN_ITEMS_NOT_MET'::VARCHAR(50),
            FORMAT('Mínimo de %s itens não atingido', v_coupon.min_items_quantity)::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF v_coupon.scope = 'SPECIFIC_USERS' AND NOT EXISTS (
        SELECT 1 FROM coupons.eligible_users eu
        WHERE eu.coupon_id = p_coupon_id AND eu.user_id = p_user_id
    ) THEN
        RETURN QUERY SELECT FALSE, 'USER_NOT_ELIGIBLE'::VARCHAR(50), 'Cupom não disponível para este usuário'::TEXT, 0::DECIMAL(10, 2);
        RETURN;
    END IF;

    IF v_coupon.max_uses_per_user IS NOT NULL AND p_user_id IS NOT NULL THEN
        SELECT COUNT(*) INTO v_user_uses
        FROM coupons.usages u
        WHERE u.coupon_id = p_coupon_id AND u.user_id = p_user_id;

        IF v_user_uses >= v_coupon.max_uses_per_user THEN
            RETURN QUERY SELECT FALSE, 'USER_LIMIT_REACHED'::VARCHAR(50),
                'Você já utilizou este cupom o máximo de vezes permitido'::TEXT, 0::DECIMAL(10, 2);
            RETURN;
        END IF;
    END IF;

    v_discount := CASE v_coupon.discount_type
        WHEN 'PERCENTAGE'   THEN p_cart_subtotal * v_coupon.discount_value / 100
        WHEN 'FIXED_AMOUNT' THEN v_coupon.discount_value
        ELSE 0
    END;

    -- Nunca passa do teto do cupom nem do subtotal
    v_discount := LEAST(v_discount, COALESCE(v_coupon.max_discount_amount, v_discount), p_cart_subtotal);

    RETURN QUERY SELECT TRUE, NULL::VARCHAR(50), NULL::TEXT, ROUND(v_discount, 2)::DECIMAL(10, 2);
END;
$$ LANGUAGE plpgsql;


-- =============================================================================
-- PARTE 8: SHARED (outbox, inbox e auditoria)
-- =============================================================================

-- OUTBOX: o evento é gravado na MESMA transação da alteração de negócio.
-- Um worker lê as pendentes e publica no RabbitMQ.
-- Nunca colocar senha, token ou dado de cartão no payload.
CREATE TABLE shared.outbox_messages (
    id              UUID PRIMARY KEY,
    producer_module VARCHAR(50) NOT NULL,
    event_type      VARCHAR(256) NOT NULL,
    event_version   INT NOT NULL,
    payload         TEXT NOT NULL,
    correlation_id  VARCHAR(128) NOT NULL,
    causation_id    VARCHAR(128),
    occurred_on     TIMESTAMPTZ NOT NULL,
    status          shared.outbox_status NOT NULL DEFAULT 'PENDING',
    attempt_count   INT NOT NULL DEFAULT 0,
    last_error      VARCHAR(2000),
    processed_on    TIMESTAMPTZ,
    claimed_on      TIMESTAMPTZ,
    claim_id        UUID,
    next_attempt_on TIMESTAMPTZ,

    CONSTRAINT ck_outbox_messages_attempt_count CHECK (attempt_count >= 0),
    CONSTRAINT ck_outbox_messages_published_processed_on CHECK (
        status <> 'PUBLISHED' OR processed_on IS NOT NULL)
);

CREATE INDEX ix_outbox_claim
    ON shared.outbox_messages (next_attempt_on, occurred_on)
    WHERE status IN ('PENDING', 'PROCESSING');

-- INBOX: cada módulo registra as mensagens que já processou.
-- A PK (consumer_module, message_id) impede processar a mesma mensagem duas vezes.
CREATE TABLE shared.inbox_messages (
    consumer_module  VARCHAR(50) NOT NULL,
    message_id       VARCHAR(128) NOT NULL,
    event_type       VARCHAR(256) NOT NULL,
    received_on      TIMESTAMPTZ NOT NULL,
    processed_on     TIMESTAMPTZ,
    status           shared.inbox_status NOT NULL DEFAULT 'PROCESSING',
    lease_expires_on TIMESTAMPTZ,

    CONSTRAINT "PK_inbox_messages" PRIMARY KEY (consumer_module, message_id)
);

CREATE INDEX ix_inbox_messages_consumer_received_on
    ON shared.inbox_messages (consumer_module, received_on);

-- AUDITORIA: quem fez o quê. old_values/new_values nunca guardam segredos.
CREATE TABLE shared.audit_logs (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    module      VARCHAR(50) NOT NULL,
    entity_type VARCHAR(100) NOT NULL,
    entity_id   UUID NOT NULL,
    action      VARCHAR(50) NOT NULL,

    old_values  JSONB,
    new_values  JSONB,

    user_id     UUID,
    ip_address  VARCHAR(45),
    user_agent  TEXT,

    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_logs_entity ON shared.audit_logs (module, entity_type, entity_id);
CREATE INDEX idx_audit_logs_user ON shared.audit_logs (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX idx_audit_logs_created ON shared.audit_logs (created_at DESC);
CREATE INDEX idx_audit_logs_created_brin ON shared.audit_logs USING BRIN (created_at);
CREATE INDEX idx_audit_logs_security
    ON shared.audit_logs (created_at DESC)
    WHERE module = 'users' AND action IN (
        'LOGIN_SUCCESS', 'LOGIN_FAILED', 'LOCKOUT', 'ACCOUNT_UNLOCKED', 'TOKEN_REUSE',
        'SESSION_REVOKED', 'REFRESH_ROTATED', 'PASSWORD_RESET', 'PASSWORD_CHANGED',
        'MFA_SETUP_STARTED', 'MFA_ENABLED', 'MFA_DISABLED', 'MFA_CHALLENGE_FAILED',
        'SOCIAL_LINK_CREATED', 'PERMISSION_DENIED', 'CSRF_REJECTED');


-- =============================================================================
-- PARTE 9: DADOS INICIAIS
-- =============================================================================

INSERT INTO users."AspNetRoles" ("Id", "Name", "NormalizedName", "ConcurrencyStamp")
VALUES
    ('0193f2a0-0000-7000-8000-000000000001', 'Customer', 'CUSTOMER', '0193f2a0-0000-7000-8000-000000000001'),
    ('0193f2a0-0000-7000-8000-000000000002', 'Admin',    'ADMIN',    '0193f2a0-0000-7000-8000-000000000002')
ON CONFLICT DO NOTHING;

COMMIT;


-- =============================================================================
-- REFERÊNCIA (não executa)
-- =============================================================================
--
-- Rotação de refresh token (decidir pelo rowcount, nunca SELECT e depois UPDATE):
--   1. UPDATE users.sessions SET refresh_token_hash = @novo, previous_token_hash = @atual,
--        previous_token_valid_until = now() + INTERVAL '15 seconds', ...
--      WHERE refresh_token_hash = @atual AND revoked_at IS NULL AND expires_at > now();
--      rowcount = 1 -> sucesso; gravar @atual em users.session_refresh_tokens.
--   2. rowcount = 0 -> procurar em previous_token_hash dentro da janela de graça.
--   3. Não achou -> se o hash está em session_refresh_tokens, é REUSO: revogar a sessão.
--   4. Hash desconhecido -> 401.
--
-- Rotinas periódicas:
--   - REFRESH MATERIALIZED VIEW CONCURRENTLY catalog.mv_product_stats;
--   - Expirar cupons, reservas de estoque/cupom, carrinhos e pagamentos PIX/Boleto;
--   - Revogar sessões com absolute_expires_at < now() (motivo ABSOLUTE_EXPIRED);
--   - Apagar mfa_challenges vencidos há mais de 1 dia;
--   - Apagar session_refresh_tokens antigos SÓ de sessões já revogadas/expiradas.
