namespace Application.Events;

// Todo evento de integração (aviso que viaja pelo RabbitMQ para outros módulos) tem estes dois campos.
public interface IIntegrationEvent
{
    Guid EventId { get; }               // identidade da mensagem: o Inbox vai usar para não processar duas vezes
    DateTimeOffset OccurredOn { get; }  // quando aconteceu
}
