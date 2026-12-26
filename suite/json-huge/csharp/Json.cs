using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, RespectNullableAnnotations = true, RespectRequiredConstructorParameters = true)]
[JsonSerializable(typeof(Catalogue))]
internal sealed partial class CatalogueJson : JsonSerializerContext;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(Report))]
internal sealed partial class ReportJson : JsonSerializerContext;

/// <summary>For writing. The default encoder escapes everything outside ASCII.</summary>
internal static class PlainJson
{
    public static readonly CatalogueJson Catalogues = new(Plain(CatalogueJson.Default));
    public static readonly ReportJson Reports = new(Plain(ReportJson.Default));

    private static JsonSerializerOptions Plain(JsonSerializerContext context) =>
        new(context.Options) { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping, Converters = { new PlainTextConverter() } };
}

/// <summary>Leaves characters outside the BMP as they are; every encoder escapes them.</summary>
internal sealed class PlainTextConverter : JsonConverter<string>
{
    public override string? Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) => reader.GetString();

    public override void Write(Utf8JsonWriter writer, string text, JsonSerializerOptions options)
    {
        if (!text.AsSpan().ContainsAnyInRange('\uD800', '\uDFFF'))
        {
            writer.WriteStringValue(text);
            return;
        }
        var json = new StringBuilder("\"");
        foreach (var rune in text.EnumerateRunes())
        {
            var character = rune.ToString();
            json.Append(rune.IsBmp ? JavaScriptEncoder.UnsafeRelaxedJsonEscaping.Encode(character) : character);
        }
        writer.WriteRawValue(json.Append('"').ToString(), skipInputValidation: true);
    }
}
