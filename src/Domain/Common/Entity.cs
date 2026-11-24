namespace Domain.Common;

/// <summary>
/// Entidade de domínio identificada por uma chave UUID. Duas entidades da mesma
/// classe com o mesmo Id representam a mesma identidade, mesmo após recarga do banco.
/// </summary>
public abstract class Entity : IEquatable<Entity>
{
    // Reservado à materialização pelo EF Core.
    protected Entity()
    {
    }

    protected Entity(Guid id)
    {
        if (id == Guid.Empty)
        {
            throw new ArgumentException("O identificador da entidade não pode ser vazio.", nameof(id));
        }

        Id = id;
    }

    public Guid Id { get; private set; }

    public bool Equals(Entity? other) =>
        ReferenceEquals(this, other) ||
        (other is not null &&
         GetType() == other.GetType() &&
         Id != Guid.Empty &&
         Id == other.Id);

    public override bool Equals(object? obj) => obj is Entity other && Equals(other);

    public override int GetHashCode() => HashCode.Combine(GetType(), Id);

    public static bool operator ==(Entity? left, Entity? right) => Equals(left, right);

    public static bool operator !=(Entity? left, Entity? right) => !Equals(left, right);
}