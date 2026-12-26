using System.Text.Json;
using System.Text.Json.Serialization;

internal sealed record Catalogue(string Owner, int GeneratedAt, List<Network> Networks);

internal sealed record Network(int Id, string Name, Contact Contact, List<Site> Sites);

internal sealed record Contact(string Email, string? Phone);

/// <param name="Position">Latitude and longitude in millionths of a degree.</param>
internal sealed record Site(string Ref, Address Address, string Venue, Pair Position, string? Notes, List<Panel> Panels);

internal sealed record Address(string Street, string? Zip, string City, string Country);

/// <param name="Size">Width and height.</param>
/// <param name="Hours">Opening and closing hour, Monday first.</param>
internal sealed record Panel(
    string Code, string? Label, Pair Size, bool Audio, string? Installed, List<Pair> Hours, List<Rate> Rates, int Weekly, List<int> Blocked, List<string> Tags,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] List<Photo>? Photos = null);

internal sealed record Rate(Daypart Daypart, int Cpm, int? MinSpend);

internal sealed record Photo(string Url, int Width, int Height);

[JsonConverter(typeof(NameConverter<Daypart>))]
internal enum Daypart { Morning, Day, Evening, Night }

/// <summary>An array of two numbers in JSON.</summary>
[JsonConverter(typeof(PairConverter))]
internal readonly record struct Pair(int First, int Second);

internal sealed class PairConverter : JsonConverter<Pair>
{
    public override Pair Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.StartArray) throw new JsonException();
        var pair = new Pair(ReadNumber(ref reader), ReadNumber(ref reader));
        return reader.Read() && reader.TokenType == JsonTokenType.EndArray ? pair : throw new JsonException();
    }

    public override void Write(Utf8JsonWriter writer, Pair pair, JsonSerializerOptions options)
    {
        writer.WriteStartArray();
        writer.WriteNumberValue(pair.First);
        writer.WriteNumberValue(pair.Second);
        writer.WriteEndArray();
    }

    private static int ReadNumber(ref Utf8JsonReader reader) =>
        reader.Read() && reader.TokenType == JsonTokenType.Number && reader.TryGetInt32(out var number) ? number : throw new JsonException();
}

/// <summary>Writes and reads the name of an enum's member, and takes no number for it.</summary>
internal sealed class NameConverter<T>() : JsonStringEnumConverter<T>(JsonNamingPolicy.CamelCase, allowIntegerValues: false)
    where T : struct, Enum;
