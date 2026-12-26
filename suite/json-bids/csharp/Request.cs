using System.Text.Json;
using System.Text.Json.Serialization;

/// <summary>The incoming dialect; fields the adapter has no use for are left out.</summary>
internal sealed record BidRequest(
    string? Id = null, long? At = null, long? Tmax = null, List<string>? Cur = null, List<string>? Bcat = null, List<string>? Badv = null,
    long? Test = null, Dooh? Dooh = null, Device? Device = null, List<Imp>? Imp = null, Source? Source = null)
{
    /// <summary>Null if the text is not JSON or has a value of the wrong type.</summary>
    public static BidRequest? Parse(byte[] text)
    {
        try
        {
            return JsonSerializer.Deserialize(text, RequestJson.Default.BidRequest);
        }
        catch (JsonException)
        {
            return null;
        }
    }
}

internal sealed record Dooh(string? Id = null, string? Name = null, List<string>? Venuetype = null, Publisher? Publisher = null);

internal sealed record Publisher(string? Id = null);

internal sealed record Device(long? W = null, long? H = null, Geo? Geo = null);

internal sealed record Geo(long? Lat = null, long? Lon = null, string? Country = null, string? City = null);

internal sealed record Source(SupplyChain? Schain = null);

internal sealed record SupplyChain(List<SupplyNode> Nodes);

internal sealed record SupplyNode(string Asi, string Sid);

internal sealed record Imp(
    string Id, long? Bidfloor = null, string? Bidfloorcur = null, long? Dt = null, Quantity? Qty = null, Video? Video = null, Banner? Banner = null, Pmp? Pmp = null);

internal sealed record Quantity(long Multiplier);

internal sealed record Video(List<string> Mimes, long? Minduration = null, long? Maxduration = null, long? W = null, long? H = null);

internal sealed record Banner(List<string> Mimes, long? W = null, long? H = null);

internal sealed record Pmp(long? PrivateAuction = null, List<Deal>? Deals = null);

internal sealed record Deal(string Id, long? Bidfloor = null, long? At = null, List<string>? Wseat = null);

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.SnakeCaseLower, RespectNullableAnnotations = true, RespectRequiredConstructorParameters = true)]
[JsonSerializable(typeof(BidRequest))]
internal sealed partial class RequestJson : JsonSerializerContext;
