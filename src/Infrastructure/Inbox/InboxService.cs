using Application.Services;
using Infrastructure.Persistence;
using Microsoft.EntityFrameworkCore;

namespace Infrastructure.Inbox;

// A implementação do IInboxService com Postgres.
public sealed class InboxService(ApplicationDbContext db, TimeProvider clock) : IInboxService
{
    public async Task<bool> TryRegisterAsync(string consumer, Guid messageId, string eventType, CancellationToken cancellationToken = default)
    {
        var now = clock.GetUtcNow();
        
        // "Anota, a não ser que já esteja anotada": o ON CONFLICT DO NOTHING faz o Postgres ignorar a linha repetida em vez de dar erro. O banco devolve quantas linhas inseriu: 1 = primeira vez,
        // 0 = já existia. Mesmo com duas entregas ao mesmo tempo, só uma consegue inserir.
        // Os {valores} viram parâmetros do SQL (nada de texto colado), então não há risco de SQL injection.
        var inserted = await db.Database.ExecuteSqlAsync($"""
                                                          INSERT INTO shared.inbox_messages (consumer_module, message_id, event_type, received_on, processed_on, status)
                                                          VALUES ({consumer}, {messageId.ToString()}, {eventType}, {now}, {now}, 'PROCESSED')
                                                          ON CONFLICT (consumer_module, message_id) DO NOTHING
                                                          """, cancellationToken);

        return inserted == 1;    
    }
}