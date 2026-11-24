using Domain.Common;
using Domain.Validations;

namespace Domain.Catalog;
// Produto à venda. É a raiz do agregado do catálogo: tudo que muda no produto passa por aqui.
public sealed class Product : AggregateRoot
{
    // "null!" = "prometo que não fica nulo": o construtor acima ou o EF sempre preenchem.
    public string Sku { get; private set; } = null!;
    public string Name { get; private set; } = null!;
    public decimal Price { get; private set; }
    public int Stock { get; private set; }
    public DateTimeOffset CreatedAt { get; private set; }
    public DateTimeOffset UpdatedAt { get; private set; }
    
    // Usado só pelo EF Core, quando ele lê o produto do banco e preenche as propriedades.
    private Product() { }

    private Product(Guid id, string sku, string name, decimal price, int stock, DateTimeOffset now)
        : base(id)
    {
        Sku = sku;
        Name = name;
        Price = price;
        Stock = stock;
        CreatedAt = now;
        UpdatedAt = now;
    }
    
    // Única porta de entrada para criar um produto: ou volta um produto válido, ou a lista de erros.
    public static Result<Product> Create(string sku, string name, decimal price, int stock, DateTimeOffset now)
    {
        var notification = new Notification();
        new ProductValidator(sku, name, price, stock, notification).Validate();
        if (notification.HasErrors) return Result.Failure<Product>(notification.Errors);
        // O id nasce aqui, no C# (decisão D2).
        var product = new Product(Guid.CreateVersion7(), sku.Trim(), name.Trim(), price, stock, now);
        return Result.Success(product);
    }
}

public sealed class ProductValidator(string sku, string name, decimal price, int stock, Notification notification) : Validator(notification)
{
    public override void Validate()
    {
        if (string.IsNullOrWhiteSpace(sku))
            AddError(ProductErrors.SkuRequired);
        else if (sku.Trim().Length > 100)
            AddError(ProductErrors.SkuTooLong);

        if (string.IsNullOrWhiteSpace(name))
            AddError(ProductErrors.NameRequired);
        else if (name.Trim().Length > 150)
            AddError(ProductErrors.NameTooLong);

        if (price < 0)
            AddError(ProductErrors.PriceNegative);

        if (stock < 0)
            AddError(ProductErrors.StockNegative);
    }
}
