using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

/// <summary>The outgoing dialect. Values that are null are left out.</summary>
internal abstract record Reply
{
    // The default encoder escapes everything outside ASCII.
    private static readonly ReplyJson Json = new(new JsonSerializerOptions(ReplyJson.Default.Options) { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });

    public byte[] ToUtf8Json() => this switch
    {
        PartnerRequest request => JsonSerializer.SerializeToUtf8Bytes(request, Json.PartnerRequest),
        Rejection rejection => JsonSerializer.SerializeToUtf8Bytes(rejection, Json.Rejection),
        _ => throw new NotSupportedException(),
    };
}

internal sealed record Rejection(string? RequestId, Reason Rejected) : Reply;

internal sealed record PartnerRequest(
    string RequestId, long ReceivedAt, long RespondBy, Auction Auction, string Currency, bool Test, PartnerScreen Screen, List<Spot> Spots,
    Blocked Blocked, List<string> Sellers, Totals Totals) : Reply;

internal sealed record PartnerScreen(
    string Code, string? Name, string? Publisher, string Venue, string? Country, string? City, long? Lat, long? Lon, string? Resolution, Orientation? Orientation);

/// <param name="Seconds">The shortest and the longest duration.</param>
internal sealed record Spot(
    [property: JsonPropertyName("spot")] string Id, Media Media, List<string> Mimes, long[] Seconds, long FloorMicros, long ImpressionsMilli, long PlayAt, bool Open,
    List<PartnerDeal> Deals);

internal sealed record PartnerDeal(string Deal, long FloorMicros, Auction Pricing, List<string> Seats);

internal sealed record Blocked(List<string> Categories, List<string> Advertisers);

internal sealed record Totals(int Spots, long ImpressionsMilli, long MinSpendMicros);

[JsonConverter(typeof(NameConverter<Reason>))]
internal enum Reason { Malformed, MissingId, MissingScreen, TimeoutTooShort, UnsupportedAuction, UnsupportedCurrency, UnknownVenue, NoUsableSpot }

[JsonConverter(typeof(NameConverter<Auction>))]
internal enum Auction { FirstPrice, SecondPrice, Fixed }

[JsonConverter(typeof(NameConverter<Orientation>))]
internal enum Orientation { Portrait, Landscape }

[JsonConverter(typeof(NameConverter<Media>))]
internal enum Media { Video, Image }

internal sealed class NameConverter<T>() : JsonStringEnumConverter<T>(JsonNamingPolicy.SnakeCaseLower)
    where T : struct, Enum;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(PartnerRequest))]
[JsonSerializable(typeof(Rejection))]
internal sealed partial class ReplyJson : JsonSerializerContext;
