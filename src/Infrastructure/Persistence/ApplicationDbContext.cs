using Domain.Catalog;
using Domain.Users;
using Infrastructure.Identity;
using Infrastructure.Inbox;
using Infrastructure.Outbox;
using Microsoft.AspNetCore.Identity;
using Microsoft.AspNetCore.Identity.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace Infrastructure.Persistence;

// A "ponte" entre as classes C# e o Postgres. Cada DbSet vira uma tabela.
// Herda de IdentityDbContext para já trazer as tabelas de usuário do ASP.NET Identity.
public class ApplicationDbContext(DbContextOptions<ApplicationDbContext> options)
    : IdentityDbContext<ApplicationUser, ApplicationRole, Guid>(options)
{
    public DbSet<Product> Products => Set<Product>();
    public DbSet<Profile> Profiles => Set<Profile>();
    public DbSet<NotificationPreferences> NotificationPreferences => Set<NotificationPreferences>();
    public DbSet<OutboxMessage> OutboxMessages => Set<OutboxMessage>();
    public DbSet<InboxMessage> InboxMessages => Set<InboxMessage>();


    protected override void OnModelCreating(ModelBuilder builder)
    {
        base.OnModelCreating(builder); // cria o mapeamento das tabelas do Identity

        // Tabelas do Identity no schema "users" (igual ao db/schema.sql), em vez de "public".
        builder.Entity<ApplicationUser>().ToTable("AspNetUsers", "users");
        builder.Entity<ApplicationRole>().ToTable("AspNetRoles", "users");
        builder.Entity<IdentityUserRole<Guid>>().ToTable("AspNetUserRoles", "users");
        builder.Entity<IdentityUserClaim<Guid>>().ToTable("AspNetUserClaims", "users");
        builder.Entity<IdentityUserLogin<Guid>>().ToTable("AspNetUserLogins", "users");
        builder.Entity<IdentityUserToken<Guid>>().ToTable("AspNetUserTokens", "users");
        builder.Entity<IdentityRoleClaim<Guid>>().ToTable("AspNetRoleClaims", "users");

        // O Identity cria o índice de e-mail sem UNIQUE. Igual ao schema.sql, ele passa a ser único:
        // é o banco que garante "um e-mail, uma conta", mesmo com dois cadastros ao mesmo tempo.
        builder.Entity<ApplicationUser>().HasIndex(u => u.NormalizedEmail).HasDatabaseName("EmailIndex").IsUnique();

        // A role "Customer" já nasce no banco, inserida pela migration (HasData).
        // Id e ConcurrencyStamp fixos (os mesmos do schema.sql): se mudassem a cada build,
        // o EF acharia que o modelo mudou e pediria uma migration nova toda vez.
        builder.Entity<ApplicationRole>().HasData(new ApplicationRole
        {
            Id = Guid.Parse("0193f2a0-0000-7000-8000-000000000001"),
            Name = ApplicationRole.Customer,
            NormalizedName = "CUSTOMER",
            ConcurrencyStamp = "0193f2a0-0000-7000-8000-000000000001"
        });

        // Procura todas as classes IEntityTypeConfiguration deste projeto (ex.: ProductConfiguration).
        builder.ApplyConfigurationsFromAssembly(typeof(ApplicationDbContext).Assembly);
    }
}

public static class DbUpdateExceptionExtensions
{
    // Responde "sim" só quando o banco recusou o INSERT/UPDATE por causa DAQUELE índice único.
    // Qualquer outro erro (outra constraint, banco fora do ar...) continua sendo erro inesperado (500).
    public static bool IsUniqueViolation(this DbUpdateException exception, string constraintName) =>
        exception.InnerException is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation } postgres // 23505
        && postgres.ConstraintName == constraintName;
}
