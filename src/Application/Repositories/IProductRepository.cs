using Domain.Catalog;

namespace Application.Repositories;

// O que os casos de uso de produto precisam do banco. Só isso: nada de "IRepository<T>" genérico.
// Quem implementa é a Infrastructure (ProductRepository), com EF Core.
public interface IProductRepository
{
    Task<Product?> GetByIdAsync(Guid id, CancellationToken cancellationToken = default);
    Task<bool> ExistsBySkuAsync(string sku, CancellationToken cancellationToken = default);
    void Add(Product product); // só anota; quem grava é o IUnitOfWork.SaveChangesAsync
}
