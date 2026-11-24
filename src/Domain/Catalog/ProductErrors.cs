using Domain.Validations;

namespace Domain.Catalog;

// Todos os erros de produto num lugar só. Mesmo formato do UserErrors.
// Código no padrão <ENTIDADE>_<CAMPO>_<PROBLEMA>.
public static class ProductErrors
{
    // --- Formato (ProductValidator) ---
    public static readonly Error SkuRequired =
        Error.Validation("O SKU é obrigatório.", "PRODUCT_SKU_REQUIRED", "sku");

    public static readonly Error SkuTooLong =
        Error.Validation("O SKU pode ter no máximo 100 caracteres.", "PRODUCT_SKU_TOO_LONG", "sku");

    public static readonly Error NameRequired =
        Error.Validation("O nome é obrigatório.", "PRODUCT_NAME_REQUIRED", "name");

    public static readonly Error NameTooLong =
        Error.Validation("O nome pode ter no máximo 150 caracteres.", "PRODUCT_NAME_TOO_LONG", "name");

    public static readonly Error PriceNegative =
        Error.Validation("O preço não pode ser negativo.", "PRODUCT_PRICE_NEGATIVE", "price");

    public static readonly Error StockNegative =
        Error.Validation("O estoque não pode ser negativo.", "PRODUCT_STOCK_NEGATIVE", "stock");

    // --- Conflito com o que já está salvo (409) ---
    public static readonly Error SkuTaken =
        Error.Conflict("Já existe um produto com este SKU.", "PRODUCT_SKU_TAKEN", "sku");

    // --- Não encontrado (404) ---
    public static readonly Error NotFound =
        Error.NotFound("Produto não encontrado.", "PRODUCT_NOT_FOUND");
}
