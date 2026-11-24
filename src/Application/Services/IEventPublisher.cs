using Application.Events;

namespace Application.Services;

// O que o Application precisa para avisar o resto do sistema. Ele não sabe que é RabbitMQ:
// quem implementa é a Infrastructure (RabbitMqPublisher).
public interface IEventPublisher
{
    Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent;
}
