using Application.Repositories;
using Domain.Catalog;
using Domain.Common;

namespace Application.UseCases.Catalog;

public sealed record GetProductByIdInput(Guid Id);

public sealed record GetProductByIdOutput(Product Product);

// Caso de uso "buscar produto pelo id".
public sealed class GetProductByIdUseCase(IProductRepository products)
    : IUseCase<GetProductByIdInput, Result<GetProductByIdOutput>>
{
    public async Task<Result<GetProductByIdOutput>> ExecuteAsync(GetProductByIdInput request, CancellationToken cancellationToken = default)
    {
        var product = await products.GetByIdAsync(request.Id, cancellationToken);

        return product is null
            ? Result.Failure<GetProductByIdOutput>(ProductErrors.NotFound)
            : Result.Success(new GetProductByIdOutput(product));
    }
}
