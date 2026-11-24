using Application.Repositories;
using Domain.Catalog;
using Microsoft.EntityFrameworkCore;

namespace Infrastructure.Persistence.Repositories;

// IProductRepository com EF Core. Usa o MESMO ApplicationDbContext da requisição que o UnitOfWork,
// por isso o UnitOfWork.SaveChangesAsync grava o que o repositório anotou.
public sealed class ProductRepository(ApplicationDbContext db) : IProductRepository
{
    public async Task<Product?> GetByIdAsync(Guid id, CancellationToken cancellationToken = default) =>
        await db.Products.FindAsync([id], cancellationToken);

    public Task<bool> ExistsBySkuAsync(string sku, CancellationToken cancellationToken = default) =>
        db.Products.AnyAsync(p => p.Sku == sku, cancellationToken);

    public void Add(Product product) => db.Products.Add(product);
}
