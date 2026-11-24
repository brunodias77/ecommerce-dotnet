namespace Application.Events;

// "Um usuário se cadastrou." V1 = versão 1 do formato.
// Sem e-mail no conteúdo (TASK-001): quem precisar, busca pelo UserId.
public sealed record UserRegisteredIntegrationEventV1(Guid EventId, Guid UserId, DateTimeOffset OccurredOn) : IIntegrationEvent
{
    public const string RoutingKey = "users.user-registered";
}
