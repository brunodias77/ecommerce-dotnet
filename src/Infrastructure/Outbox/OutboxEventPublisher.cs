using System.Text.Json;
using Application.Events;
using Application.Services;
using Infrastructure.Persistence;

namespace Infrastructure.Outbox;

// A nova implementação do IEventPublisher. Ela NÃO fala com o RabbitMQ: só anota o evento na tabela shared.outbox_messages. Como usa o mesmo ApplicationDbContext do caso de uso, a linha é gravada no MESMO SaveChanges (e na mesma transação) do usuário. Ou os dois ficam, ou nenhum.
public sealed class OutboxEventPublisher(ApplicationDbContext db) : IEventPublisher
{
    public Task PublishAsync<TEvent>(string routingKey, TEvent integrationEvent) where TEvent : IIntegrationEvent
    {
        var payload = JsonSerializer.Serialize(integrationEvent, JsonSerializerOptions.Web); // JSON em camelCase
        db.OutboxMessages.Add(new OutboxMessage(integrationEvent.EventId, routingKey, payload, integrationEvent.OccurredOn));
        return Task.CompletedTask; // nada vai para o banco aqui: quem grava e o IUnitOfWork.SaveChangesAsync.
    }
}