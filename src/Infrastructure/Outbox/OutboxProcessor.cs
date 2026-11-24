using Infrastructure.Messaging;
using Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Infrastructure.Outbox;

// O "carteiro" do Outbox: a cada 2 segundos, pega as mensagens pendentes e envia para o RabbitMQ. Se o RabbitMQ estiver fora do ar, a mensagem continua PENDING e é tentada de novo na próxima rodada.
public sealed class OutboxProcessor(IServiceScopeFactory scopeFactory, RabbitMqPublisher publisher, TimeProvider clock, ILogger<OutboxProcessor> logger) : BackgroundService
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(2);
    private const int BatchSize = 20; // no maximo 20 mensagens por rodada.
    
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        // PeriodicTimer = um despertador que toca a cada 2 segundos, até a API desligar.
        using var timer = new PeriodicTimer(Interval);
        
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    await PublishPendingAsync(stoppingToken);
                }
                catch (Exception exception) when (exception is not OperationCanceledException)
                {
                    // Erro inesperado (ex.: o banco caiu). Registra e tenta de novo na próxima rodada, em vez de derrubar o processador para sempre.
                    logger.LogError(exception, "Falha na rodada do Outbox");
                }

            }
        }
        catch (OperationCanceledException)
        {
            // A API está desligando: sair do loop é o esperado.
        }

        throw new NotImplementedException();
    }

    private async Task PublishPendingAsync(CancellationToken cancellationToken)
    {
        // O BackgroundService vive a aplicação inteira, mas o ApplicationDbContext é "um por requisição" (Scoped). Por isso criamos um escopo novo a cada rodada, como se fosse uma requisição.
        using var scope = scopeFactory.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
        var messages = await db.OutboxMessages
            .Where(m => m.Status == OutboxStatus.Pending)
            .OrderBy(m => m.OccurredOn) // as mais antigas primeiro: os eventos saem na ordem em que aconteceram
            .Take(BatchSize)
            .ToListAsync(cancellationToken);
        
        foreach (var message in messages)
        {
            try
            {
                await publisher.PublishAsync(message.EventType, message.Id, message.Payload, cancellationToken);
                message.MarkPublished(clock.GetUtcNow());
                logger.LogInformation("Outbox: evento {EventType} {EventId} enviado", message.EventType, message.Id);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                message.MarkAttemptFailed(exception.Message);
                logger.LogWarning("Outbox: falha ao enviar {EventId} (tentativa {Attempt}): {Error}", message.Id, message.AttemptCount, exception.Message);
                await db.SaveChangesAsync(cancellationToken);
                break; // o RabbitMQ provavelmente está fora: nem tenta as próximas, espera a próxima rodada
            }
            // Grava logo depois de cada envio. Se a API cair entre o envio e esta linha, a mensagem continua PENDING e será enviada DE NOVO: o consumer pode receber repetida (o Inbox resolve).
            await db.SaveChangesAsync(cancellationToken);
        }
    }

}
