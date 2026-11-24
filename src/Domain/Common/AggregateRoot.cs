namespace Domain.Common;
/// <summary>
/// Raiz de agregado: a "porta de entrada" de um grupo de objetos que muda junto.
/// Ex.: Order é a raiz; OrderItem só muda passando pela Order.
/// Ela também anota os eventos de domínio que aconteceram, para o Outbox gravar depois.
/// </summary>
public abstract class AggregateRoot : Entity
{
    private readonly List<IDomainEvent> _domainEvents = [];
    public IReadOnlyCollection<IDomainEvent> DomainEvents => _domainEvents.AsReadOnly();
    //Reservado ao EF
    protected AggregateRoot() {}
    protected AggregateRoot(Guid id) : base(id) { }
    
    // A propria entidade chama quando algo importante acontece
    protected void RaiseDomainEvent(IDomainEvent domainEvent) 
    {
        ArgumentNullException.ThrowIfNull(domainEvent);
        _domainEvents.Add(domainEvent);
    }
    // Chamado depois que os eventos foram gravados no Outbox, para nao gravar duas vezes
    public void ClearDomainEvents() => _domainEvents.Clear();
    
}