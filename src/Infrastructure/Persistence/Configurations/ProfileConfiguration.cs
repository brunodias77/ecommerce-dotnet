using Domain.Users;
using Infrastructure.Identity;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Infrastructure.Persistence.Configurations;

// Tabela users.profiles (igual ao db/schema.sql, só com as colunas que o cadastro usa).
public sealed class ProfileConfiguration : IEntityTypeConfiguration<Profile>
{
    public void Configure(EntityTypeBuilder<Profile> builder)
    {
        builder.ToTable("profiles", "users");
        builder.HasKey(p => p.Id);
        builder.Property(p => p.Id).ValueGeneratedNever(); // o id nasce no C# (D2)

        builder.Property(p => p.PreferredLanguage).HasMaxLength(5);
        builder.Property(p => p.PreferredCurrency).HasMaxLength(3);

        // Um perfil por usuário: chave estrangeira para AspNetUsers + índice único em user_id.
        // Se o usuário for apagado, o perfil vai junto (ON DELETE CASCADE).
        builder.HasOne<ApplicationUser>().WithOne().HasForeignKey<Profile>(p => p.UserId).OnDelete(DeleteBehavior.Cascade);
        builder.HasIndex(p => p.UserId).IsUnique().HasDatabaseName("ux_profiles_user_id");
    }
}

// Tabela users.notification_preferences.
public sealed class NotificationPreferencesConfiguration : IEntityTypeConfiguration<NotificationPreferences>
{
    public void Configure(EntityTypeBuilder<NotificationPreferences> builder)
    {
        builder.ToTable("notification_preferences", "users");
        builder.HasKey(n => n.Id);
        builder.Property(n => n.Id).ValueGeneratedNever();

        builder.HasOne<ApplicationUser>().WithOne().HasForeignKey<NotificationPreferences>(n => n.UserId).OnDelete(DeleteBehavior.Cascade);
        builder.HasIndex(n => n.UserId).IsUnique().HasDatabaseName("ux_notification_preferences_user_id");
    }
}
