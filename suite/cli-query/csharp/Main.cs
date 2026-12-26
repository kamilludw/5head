using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

if (args is not [var path, ..])
{
    Console.Error.WriteLine("usage: cli-query <file>");
    return 1;
}
try
{
    // The default encoder escapes everything outside ASCII.
    var json = new ExportJson(new JsonSerializerOptions(ExportJson.Default.Options) { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });
    var export = JsonSerializer.Deserialize(File.ReadAllBytes(path), json.Export) ?? throw new JsonException("the export is null");
    using var output = Console.OpenStandardOutput();
    output.Write([.. JsonSerializer.SerializeToUtf8Bytes(Query.MakeReport(export), json.Report), (byte)'\n']);
    return 0;
}
catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
{
    Console.Error.WriteLine(e.Message);
    return 1;
}

[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase, RespectNullableAnnotations = true, RespectRequiredConstructorParameters = true,
    UseStringEnumConverter = true, WriteIndented = true)]
[JsonSerializable(typeof(Export))]
[JsonSerializable(typeof(Report))]
internal sealed partial class ExportJson : JsonSerializerContext;
