using Domain.Catalog;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace Infrastructure.Persistence.Configurations;

// Como o Product vira a tabela catalog.products (igual ao db/schema.sql).
public class ProductConfiguration : IEntityTypeConfiguration<Product>
{
    public void Configure(EntityTypeBuilder<Product> builder)
    {
        builder.ToTable("products", "catalog", table =>
        {
            table.HasCheckConstraint("chk_products_name", "char_length(trim(name)) > 0");
            table.HasCheckConstraint("chk_products_price", "price >= 0");
            table.HasCheckConstraint("chk_products_stock", "stock >= 0");
        });

        builder.HasKey(p => p.Id);
        builder.Property(p => p.Id).ValueGeneratedNever(); // o id vem do C#, não do banco

        builder.Property(p => p.Sku).HasMaxLength(100);     // VARCHAR(100)
        builder.Property(p => p.Name).HasMaxLength(150);    // VARCHAR(150)
        builder.Property(p => p.Price).HasPrecision(10, 2); // DECIMAL(10, 2)

        builder.HasIndex(p => p.Sku).IsUnique().HasDatabaseName("uq_products_sku");

        builder.Ignore(p => p.DomainEvents); // eventos vivem só na memória, não viram coluna
    }
}
