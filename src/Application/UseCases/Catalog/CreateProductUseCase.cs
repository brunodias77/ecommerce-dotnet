using Application.Common;
using Application.Exceptions;
using Application.Repositories;
using Domain.Catalog;
using Domain.Common;

namespace Application.UseCases.Catalog;

// O que entra e o que sai do caso de uso. Não é o JSON da API: é o "idioma" do Application.
public sealed record CreateProductInput(string Sku, string Name, decimal Price, int Stock);

public sealed record CreateProductOutput(Product Product);

// Caso de uso "cadastrar produto": o fluxo inteiro, sem HTTP e sem EF Core.
// Só conhece interfaces (IProductRepository, IUnitOfWork). Quem são as classes de verdade, ele não sabe.
public sealed class CreateProductUseCase(IProductRepository products, IUnitOfWork unitOfWork, TimeProvider clock)
    : IUseCase<CreateProductInput, Result<CreateProductOutput>>
{
    public async Task<Result<CreateProductOutput>> ExecuteAsync(CreateProductInput request, CancellationToken cancellationToken = default)
    {
        var result = Product.Create(request.Sku, request.Name, request.Price, request.Stock, clock.GetUtcNow());
        if (result.IsFailure)
            return Result.Failure<CreateProductOutput>(result.Errors); // erros de validação do domínio

        var product = result.Value;

        // Esta pergunta só evita a exceção no caso comum. Quem garante de verdade é o índice único.
        if (await products.ExistsBySkuAsync(product.Sku, cancellationToken))
            return Result.Failure<CreateProductOutput>(ProductErrors.SkuTaken);

        products.Add(product);
        try
        {
            await unitOfWork.SaveChangesAsync(cancellationToken);
        }
        catch (DuplicateKeyException exception) when (exception.ConstraintName == "uq_products_sku")
        {
            // Outro cadastro com o mesmo SKU salvou entre o ExistsBySkuAsync e o SaveChanges.
            return Result.Failure<CreateProductOutput>(ProductErrors.SkuTaken);
        }

        return Result.Success(new CreateProductOutput(product));
    }
}
