using Application.Common;
using Application.Repositories;
using Application.Services;
using Infrastructure.Identity;
using Infrastructure.Inbox;
using Infrastructure.Messaging;
using Infrastructure.Outbox;
using Infrastructure.Persistence;
using Infrastructure.Persistence.Repositories;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using RabbitMQ.Client;

namespace Infrastructure;

public static class InfrastructureDependencyInjection
{
    public static IServiceCollection AddInfrastructure(this IServiceCollection services, IConfiguration configuration)
    {
        // --- Banco de dados -------------------------------------------------
        string connectionString = configuration.GetConnectionString("ecommerce") ?? "Host=localhost;Port=5432;Database=ecommerce;Username=postgres;Password=postgres";
        services.AddDbContext<ApplicationDbContext>(options =>
            options.UseNpgsql(connectionString)
                   .UseSnakeCaseNamingConvention() // CreatedAt -> created_at (decisão D1)
                   // O EF loga como ERRO todo SaveChanges que falha, antes de sabermos se o código vai
                   // tratar a falha (ex.: SKU repetido vira 409). Rebaixamos esses 2 avisos para Debug.
                   // Falha que ninguém tratou continua no log: o UseExceptionHandler registra.
                   .ConfigureWarnings(warnings => warnings.Log(
                       (RelationalEventId.CommandError, LogLevel.Debug),
                       (CoreEventId.SaveChangesFailed, LogLevel.Debug))));

        // --- Identity (usuários, senhas, roles) --------------------------------
        // "Core" = só o essencial: UserManager, RoleManager, hash de senha.
        // Sem cookie e sem login: o cadastro não abre sessão (TASK-001).
        services.AddIdentityCore<ApplicationUser>(options =>
            {
                options.User.RequireUniqueEmail = true;         // e-mail repetido vira erro DuplicateEmail
                options.Password.RequiredLength = 8;            // padrão do Identity é 6
                options.Password.RequireNonAlphanumeric = false; // não exige símbolo (!@#)
                // Continuam ligados (padrão): pelo menos um número, uma minúscula e uma maiúscula.
            })
            .AddRoles<ApplicationRole>()                          // liga as roles (RoleManager, AddToRoleAsync)
            .AddEntityFrameworkStores<ApplicationDbContext>();    // salva tudo pelo nosso DbContext

        // --- Implementações das interfaces do Application -------------------------
        // "Quando alguém pedir IProductRepository, entregue um ProductRepository."
        // Scoped = um por requisição, todos com o mesmo ApplicationDbContext (que também é Scoped).
        services.AddScoped<IUnitOfWork, UnitOfWork>();
        services.AddScoped<IProductRepository, ProductRepository>();
        services.AddScoped<IProfileRepository, ProfileRepository>();
        services.AddScoped<INotificationPreferencesRepository, NotificationPreferencesRepository>();
        services.AddScoped<IIdentityService, IdentityService>();

        // --- RabbitMQ ------------------------------------------------------------
        string rabbitMqUri = configuration.GetConnectionString("rabbitmq") ?? "amqp://guest:guest@localhost:5672";
        // Uma conexão só para a aplicação inteira: abrir conexão é caro (é como abrir uma linha telefônica).
        // Singleton = criada uma vez, na primeira vez que alguém pedir, e reaproveitada até a API desligar.
        services.AddSingleton(_ =>
        {
            var factory = new ConnectionFactory { Uri = new Uri(rabbitMqUri), ClientProvidedName = "ecommerce-api" };
            // O DI não tem fábrica assíncrona, por isso o GetAwaiter().GetResult(). Roda uma vez só, na subida.
            return factory.CreateConnectionAsync().GetAwaiter().GetResult();
        });
        services.AddSingleton<RabbitMqPublisher>();
        // --- Outbox --------------------------------------------------------------
        // O caso de uso pede IEventPublisher e recebe o OutboxEventPublisher: o evento vai para a tabela, na mesma transação. Scoped porque usa o ApplicationDbContext da requisição.
        services.AddScoped<IEventPublisher, OutboxEventPublisher>();
        // O "carteiro": roda em segundo plano e envia as mensagens pendentes para o RabbitMQ.
        services.AddHostedService<OutboxProcessor>();
        // --- Inbox ---------------------------------------------------------------
        // Scoped porque usa o ApplicationDbContext: precisa ser o mesmo do caso de uso, para a
        // anotação entrar na mesma transação.
        services.AddScoped<IInboxService, InboxService>();
        return services;
    }

}
