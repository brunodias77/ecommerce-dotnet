using Application.UseCases;
using Application.UseCases.Cart;
using Application.UseCases.Catalog;
using Application.UseCases.Users;
using Domain.Common;
using Microsoft.Extensions.DependencyInjection;

namespace Application;

public static class ApplicationDependencyInjection
{
    // "Quando alguém pedir IUseCase<CreateProductInput, ...>, entregue um CreateProductUseCase."
    // Scoped = um novo a cada requisição, o mesmo tempo de vida dos repositórios e do Unit of Work.
    public static IServiceCollection AddApplication(this IServiceCollection services)
    {
        services.AddScoped<IUseCase<CreateProductInput, Result<CreateProductOutput>>, CreateProductUseCase>();
        services.AddScoped<IUseCase<GetProductByIdInput, Result<GetProductByIdOutput>>, GetProductByIdUseCase>();
        services.AddScoped<IUseCase<RegisterUserInput, Result<RegisterUserOutput>>, RegisterUserUseCase>();
        services.AddScoped<IUseCase<HandleUserRegisteredInput, Result<HandleUserRegisteredOutput>>, HandleUserRegisteredUseCase>();
        return services;
    }
}
