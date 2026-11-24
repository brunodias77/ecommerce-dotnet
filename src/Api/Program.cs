using Api.Consumers;
using Api.Logging;
using Application;
using Infrastructure;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Infrastructure;
using Serilog;

// Inicializa o logger para registrar falhas durante a criação da aplicação.
Log.Logger = new LoggerConfiguration()
    .WriteTo.Console(theme: DraculaConsoleTheme.Theme)
    .CreateBootstrapLogger();
try
{
    var builder = WebApplication.CreateBuilder(args);

    // Configura o logging com as opções da aplicação e os serviços registrados.
    builder.Services.AddSerilog((services, configuration) => configuration
        .ReadFrom.Configuration(builder.Configuration) // níveis de log: seção "Serilog" do appsettings.json
        .ReadFrom.Services(services)
        .WriteTo.Console(theme: DraculaConsoleTheme.Theme)); // para onde vão os logs: o console

    // Banco de dados (DbContext + Postgres + snake_case), registrado pela Infrastructure.
    builder.Services.AddInfrastructure(builder.Configuration);

    // Casos de uso (CreateProductUseCase, RegisterUserUseCase...), registrados pelo Application.
    builder.Services.AddApplication();

    // Consumer do RabbitMQ: roda em segundo plano, junto com a API.
    builder.Services.AddHostedService<UserRegisteredConsumer>();

    // O relógio do sistema (decisão D4). Nos testes, trocamos por um relógio falso.
    builder.Services.AddSingleton(TimeProvider.System);

    builder.Services
        .AddControllers(options =>
            // Sem isto, o ASP.NET trata todo "string" não anulável como [Required] e responde 400
            // sozinho, em inglês, antes do nosso domínio validar. Quem valida é o Product.Create.
            options.SuppressImplicitRequiredAttributeForNonNullableReferenceTypes = true)
        .ConfigureApiBehaviorOptions(options =>
            // Corpo ilegível (JSON quebrado, vazio, texto no lugar de número): 400 no nosso formato.
            options.InvalidModelStateResponseFactory = context =>
            {
                var factory = context.HttpContext.RequestServices.GetRequiredService<ProblemDetailsFactory>();
                var problem = factory.CreateProblemDetails(
                    context.HttpContext,
                    statusCode: StatusCodes.Status400BadRequest,
                    detail: "O corpo da requisição não é um JSON válido no formato esperado.");
                problem.Extensions["code"] = "INVALID_REQUEST_BODY";
                return new BadRequestObjectResult(problem);
            });

    // Respostas de erro no formato da RFC 9457 (Problem Details), decisão D6.
    builder.Services.AddProblemDetails(options =>
        options.CustomizeProblemDetails = context =>
            context.ProblemDetails.Instance = context.HttpContext.Request.Path); // qual URL deu o problema

    builder.Services.AddOpenApi();

    var app = builder.Build();

    app.UseExceptionHandler(); // exceção não tratada -> 500 em Problem Details (sem vazar o stack trace)
    app.UseStatusCodePages();  // 404/405 "vazios" (rota que não existe) -> Problem Details

    if (app.Environment.IsDevelopment())
    {
        app.MapOpenApi(); // descrição da API em /openapi/v1.json
    }

    app.MapControllers(); // procura as classes com [ApiController] e cria as rotas delas

    app.Run();
}
catch (Exception exception) when (exception is not HostAbortedException)
{
    // Registra falhas fatais e sinaliza o encerramento com erro.
    Log.Fatal(exception, "API terminated unexpectedly");
    Environment.ExitCode = 1;
}
finally
{
    // Garante a gravação dos logs pendentes antes de encerrar.
    await Log.CloseAndFlushAsync();
}
