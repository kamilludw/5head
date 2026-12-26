using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, RespectNullableAnnotations = true, RespectRequiredConstructorParameters = true)]
[JsonSerializable(typeof(RawWeather))]
[JsonSerializable(typeof(RawFixtures))]
[JsonSerializable(typeof(RawStock))]
[JsonSerializable(typeof(RawPrices))]
internal sealed partial class ProviderJson : JsonSerializerContext;

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, UseStringEnumConverter = true, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull)]
[JsonSerializable(typeof(Document))]
internal sealed partial class DocumentJson : JsonSerializerContext;

internal static class Json
{
    public static readonly ProviderJson Providers = new(Relaxed(ProviderJson.Default));
    public static readonly DocumentJson Decisions = new(Relaxed(DocumentJson.Default));

    /// <summary>The default encoder escapes everything outside ASCII.</summary>
    private static JsonSerializerOptions Relaxed(JsonSerializerContext context) =>
        new(context.Options) { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
}
