using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.Json.Serialization.Metadata;

namespace FiveHead.Servers;

/// <summary>The little that the three services share.</summary>
internal static class Service
{
    /// <summary>Answers /healthz, and gives unknown routes and bad requests their JSON body.</summary>
    public static WebApplication Create(string[] args, params IJsonTypeInfoResolver[] types)
    {
        var builder = WebApplication.CreateSlimBuilder(args);
        builder.Logging.AddFilter("Microsoft.AspNetCore", LogLevel.Warning);
        builder.Services.ConfigureHttpJsonOptions(json =>
        {
            var options = json.SerializerOptions;
            options.TypeInfoResolver = JsonTypeInfoResolver.Combine([ServiceJson.Default, .. types]);
            options.Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping;
            options.NumberHandling = JsonNumberHandling.Strict;
            options.PropertyNameCaseInsensitive = false;
            options.RespectNullableAnnotations = true;
            options.RespectRequiredConstructorParameters = true;
        });

        var app = builder.Build();
        app.UseStatusCodePages(context =>
        {
            var response = context.HttpContext.Response;
            // A known path with an unknown method is a 405, and a body that isn't called JSON a 415.
            var isUnknown = response.StatusCode is StatusCodes.Status404NotFound or StatusCodes.Status405MethodNotAllowed;
            response.StatusCode = isUnknown ? StatusCodes.Status404NotFound : StatusCodes.Status400BadRequest;
            return response.WriteAsJsonAsync(new Failure(isUnknown ? "not_found" : "bad_request"), ServiceJson.Default.Failure);
        });
        app.MapGet("/healthz", () => Success.Instance);
        return app;
    }

    public static void Listen(this WebApplication app) => app.Run($"http://*:{app.Configuration.GetValue("PORT", 8080)}");
}

internal sealed record Success(bool Ok)
{
    public static readonly Success Instance = new(true);
}

internal sealed record Failure(string Error);

[JsonSourceGenerationOptions(JsonSerializerDefaults.Web)]
[JsonSerializable(typeof(Success))]
[JsonSerializable(typeof(Failure))]
internal sealed partial class ServiceJson : JsonSerializerContext;
