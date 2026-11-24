using Infrastructure.Outbox;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using System.Text.Json;

namespace Infrastructure.Persistence.Configurations;

// Tabela shared.outbox_messages (igual ao db/schema.sql, só com as colunas que este passo usa).
public class OutboxMessageConfiguration : IEntityTypeConfiguration<OutboxMessage>
{
    public void Configure(EntityTypeBuilder<OutboxMessage> builder)
    {
        builder.ToTable("outbox_messages", "shared", t =>
        {
            t.HasCheckConstraint("ck_outbox_messages_status", "status IN ('PENDING', 'PROCESSING', 'PUBLISHED', 'FAILED')");
            t.HasCheckConstraint("ck_outbox_messages_attempt_count", "attempt_count >= 0");
            // Publicada sem data de envio não faz sentido: o banco recusa.
            t.HasCheckConstraint("ck_outbox_messages_published_processed_on", "status <> 'PUBLISHED' OR processed_on IS NOT NULL");
        });

        builder.HasKey(m => m.Id);
        builder.Property(m => m.Id).ValueGeneratedNever(); // o id é o EventId, gerado no C# (D2)

        builder.Property(m => m.EventType).HasMaxLength(256);
        builder.Property(m => m.LastError).HasMaxLength(2000);

        // Enum salvo como texto em UPPER_SNAKE (decisão D3): Pending -> "PENDING".
        builder.Property(m => m.Status)
            .HasConversion(
                status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()),
                text => Enum.Parse<OutboxStatus>(text.Replace("_", ""), true))
            .HasMaxLength(20);

        // O OutboxProcessor pergunta "quais estão pendentes, das mais antigas para as mais novas?" a cada 2 segundos. Este índice só guarda as pendentes, então fica pequeno e rápido.
        builder.HasIndex(m => m.OccurredOn)
            .HasDatabaseName("ix_outbox_messages_pending")
            .HasFilter("status = 'PENDING'");    }
}