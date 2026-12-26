using System.Text.Encodings.Web;
using FiveHead.Exchange;

var builder = WebApplication.CreateSlimBuilder(args);
var configuration = builder.Configuration;
builder.Logging.AddFilter("Microsoft.AspNetCore", LogLevel.Warning);
builder.Services.AddSingleton(Database.Open(Required("DATABASE_URL"), configuration.GetValue("POOL_SIZE", 16)));
builder.Services.AddSingleton(new Tokens(Required("AUTH_SECRET")));
builder.Services.ConfigureHttpJsonOptions(json =>
{
    json.SerializerOptions.TypeInfoResolver = ExchangeJson.Default;
    json.SerializerOptions.Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping;
});

var app = builder.Build();
app.UseExceptionHandler(ApiException.Handler);
app.MapGet("/healthz", () => new Health(true));
app.MapMarkets();
app.MapTrading();
// Without this, a known path with an unknown method would be a 405.
app.MapFallback("{**path}", _ => throw ApiException.NotFound());
app.Run($"http://*:{configuration.GetValue("PORT", 8080)}");

string Required(string name) => configuration[name] ?? throw new InvalidOperationException($"{name} is not set");
