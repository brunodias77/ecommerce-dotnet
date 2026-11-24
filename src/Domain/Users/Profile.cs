using Domain.Common;

namespace Domain.Users;

// Os dados do usuário que são NOSSOS (login e senha são do Identity, na Infrastructure).
// Um perfil por usuário: o UserId aponta para a linha de users."AspNetUsers".
public sealed class Profile : Entity
{
    public Guid UserId { get; private set; }
    public string PreferredLanguage { get; private set; } = null!;
    public string PreferredCurrency { get; private set; } = null!;
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? UpdatedAt { get; private set; } // null até a primeira alteração

    private Profile() { } // usado só pelo EF Core

    private Profile(Guid id, Guid userId, DateTimeOffset now) : base(id)
    {
        UserId = userId;
        PreferredLanguage = "pt-BR"; // mesmos padrões do db/schema.sql
        PreferredCurrency = "BRL";
        CreatedAt = now;
    }

    // Não tem o que validar: quem chama já tem um usuário criado. Por isso não volta Result.
    public static Profile Create(Guid userId, DateTimeOffset now) => new(Guid.CreateVersion7(), userId, now);
}

// Quais avisos o usuário quer receber. Também um por usuário.
public sealed class NotificationPreferences : Entity
{
    public Guid UserId { get; private set; }
    public bool EmailEnabled { get; private set; }
    public bool PushEnabled { get; private set; }
    public bool SmsEnabled { get; private set; }
    public bool OrderUpdates { get; private set; }
    public bool Promotions { get; private set; }
    public bool PriceDrops { get; private set; }
    public bool BackInStock { get; private set; }
    public bool Newsletter { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset? UpdatedAt { get; private set; }

    private NotificationPreferences() { } // usado só pelo EF Core

    private NotificationPreferences(Guid id, Guid userId, DateTimeOffset now) : base(id)
    {
        UserId = userId;
        // Os valores padrão do db/schema.sql: tudo ligado, menos SMS e newsletter.
        EmailEnabled = true;
        PushEnabled = true;
        SmsEnabled = false;
        OrderUpdates = true;
        Promotions = true;
        PriceDrops = true;
        BackInStock = true;
        Newsletter = false;
        CreatedAt = now;
    }

    public static NotificationPreferences CreateDefault(Guid userId, DateTimeOffset now) =>
        new(Guid.CreateVersion7(), userId, now);
}
