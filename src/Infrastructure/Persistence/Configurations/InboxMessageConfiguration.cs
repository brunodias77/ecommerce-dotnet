using System.Text.Json;
using Infrastructure.Inbox;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Infrastructure.Persistence.Configurations;

// Tabela shared.inbox_messages (igual ao db/schema.sql, só com as colunas que este passo usa).
public sealed class InboxMessageConfiguration : IEntityTypeConfiguration<InboxMessage>
{
    public void Configure(EntityTypeBuilder<InboxMessage> builder)
    {
        builder.ToTable("inbox_messages", "shared", t =>
            t.HasCheckConstraint("ck_inbox_messages_status", "status IN ('PROCESSING', 'PROCESSED', 'FAILED')"));

        // A chave é o PAR (módulo, mensagem): o banco nunca deixa o mesmo módulo anotar a mesma
        // mensagem duas vezes. Outro módulo (ex.: "email") pode anotar a mesma mensagem, para ele.
        builder.HasKey(m => new { m.ConsumerModule, m.MessageId }).HasName("pk_inbox_messages");

        builder.Property(m => m.ConsumerModule).HasMaxLength(50);
        builder.Property(m => m.MessageId).HasMaxLength(128);
        builder.Property(m => m.EventType).HasMaxLength(256);

        // Enum salvo como texto em UPPER_SNAKE (decisão D3): Processed -> "PROCESSED".
        builder.Property(m => m.Status)
            .HasConversion(
                status => JsonNamingPolicy.SnakeCaseUpper.ConvertName(status.ToString()),
                text => Enum.Parse<InboxStatus>(text.Replace("_", ""), true))
            .HasMaxLength(20);
    }
}