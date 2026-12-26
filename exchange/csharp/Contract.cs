using System.Text.Json.Serialization;
using Npgsql;

namespace FiveHead.Exchange;

internal sealed record Health(bool Ok);

internal sealed record ErrorBody(string Error);

internal record Market(int Id, string Slug, string Question, string Category, string Status, string? Outcome, int? LastPrice, long Volume)
{
    public const string Columns = "id, slug, question, category, status, outcome, last_price, volume";

    public static Market Read(NpgsqlDataReader row) => new(
        row.GetInt32(0), row.GetString(1), row.GetString(2), row.GetString(3), row.GetString(4),
        row.IsDBNull(5) ? null : row.GetString(5), row.IsDBNull(6) ? null : row.GetInt32(6), row.GetInt64(7));
}

internal sealed record MarketPage(List<Market> Markets, int? Next);

internal readonly record struct Level(int Price, int Qty);

internal sealed record Book(IEnumerable<Level> Yes, IEnumerable<Level> No);

internal sealed record MarketWithBook : Market
{
    public MarketWithBook(Market market, Book book)
        : base(market) => Book = book;

    [JsonPropertyOrder(1)]
    public Book Book { get; }
}

internal sealed record SimulationRequest(int Paths, int Steps, uint Seed);

internal sealed record ResolutionRequest(string Outcome);

internal sealed record Resolution(Market Market, int PaidUsers, long PaidTotal);

internal sealed record NewUser(string Name);

internal sealed record User(int Id, string Name, long Balance, string Token);

internal sealed record OrderRequest(string Outcome, int Price, int Qty);

internal sealed record Order(int Id, int MarketId, string Outcome, int Price, int Qty, int Remaining, string Status);

internal readonly record struct TradeFill(int TradeId, int Price, int Qty);

internal sealed record PlacedOrder(Order Order, IEnumerable<TradeFill> Fills, long Balance);

internal sealed record CancelledOrder(Order Order, long Balance);

internal sealed record Position(int MarketId, string Slug, long Yes, long No, long Value);

internal sealed record OpenOrder(int Id, int MarketId, string Outcome, int Price, int Remaining);

internal sealed record Portfolio(long Balance, long Equity, List<Position> Positions, List<OpenOrder> OpenOrders);

[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    RespectNullableAnnotations = true,
    RespectRequiredConstructorParameters = true)]
[JsonSerializable(typeof(Health))]
[JsonSerializable(typeof(ErrorBody))]
[JsonSerializable(typeof(MarketPage))]
[JsonSerializable(typeof(MarketWithBook))]
[JsonSerializable(typeof(Analytics))]
[JsonSerializable(typeof(SimulationRequest))]
[JsonSerializable(typeof(Simulation))]
[JsonSerializable(typeof(ResolutionRequest))]
[JsonSerializable(typeof(Resolution))]
[JsonSerializable(typeof(NewUser))]
[JsonSerializable(typeof(User))]
[JsonSerializable(typeof(OrderRequest))]
[JsonSerializable(typeof(PlacedOrder))]
[JsonSerializable(typeof(CancelledOrder))]
[JsonSerializable(typeof(Portfolio))]
internal sealed partial class ExchangeJson : JsonSerializerContext;
