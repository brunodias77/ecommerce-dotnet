using Application.UseCases;
using Application.UseCases.Catalog;
using Domain.Catalog;
using Domain.Common;
using Microsoft.AspNetCore.Mvc;

namespace Api.Controllers;

[ApiController]
[Route("api/v1/products")] // todas as rotas deste Controller começam com /api/v1/products
public sealed class ProductsController(
    IUseCase<CreateProductInput, Result<CreateProductOutput>> createProduct,
    IUseCase<GetProductByIdInput, Result<GetProductByIdOutput>> getProductById) : ApiControllerBase
{
    // POST /api/v1/products
    [HttpPost]
    public async Task<IActionResult> Create(CreateProductRequest request, CancellationToken cancellationToken)
    {
        var input = new CreateProductInput(request.Sku, request.Name, request.Price, request.Stock);
        var result = await createProduct.ExecuteAsync(input, cancellationToken);
        if (result.IsFailure)
            return Problem(result.Errors); // 400 (validação) ou 409 (SKU repetido)

        var product = result.Value.Product;

        // 201 + cabeçalho Location apontando para o GetById abaixo.
        return CreatedAtAction(nameof(GetById), new { id = product.Id }, ProductResponse.From(product));
    }

    // GET /api/v1/products/{id}
    [HttpGet("{id:guid}")]
    public async Task<IActionResult> GetById(Guid id, CancellationToken cancellationToken)
    {
        var result = await getProductById.ExecuteAsync(new GetProductByIdInput(id), cancellationToken);

        return result.IsFailure
            ? Problem(result.Errors) // 404
            : Ok(ProductResponse.From(result.Value.Product));
    }
}

// O formato do JSON de entrada e de saída. Nunca devolvemos a entidade direto.
public sealed record CreateProductRequest(string Sku, string Name, decimal Price, int Stock);

public sealed record ProductResponse(Guid Id, string Sku, string Name, decimal Price, int Stock, DateTimeOffset CreatedAt)
{
    public static ProductResponse From(Product product) =>
        new(product.Id, product.Sku, product.Name, product.Price, product.Stock, product.CreatedAt);
}
