using System.Collections.Concurrent;
using System.Text.Json.Serialization;
using FiveHead.Servers;
using Microsoft.AspNetCore.Http.HttpResults;

var entries = new ConcurrentDictionary<string, Entry>();

var app = Service.Create(args, TinyJson.Default);
app.MapGet("/kv/{key}", Results<Ok<Entry>, NotFound> (string key) =>
    entries.TryGetValue(key, out var entry) ? TypedResults.Ok(entry) : TypedResults.NotFound());
app.MapPut("/kv/{key}", (string key, Write write) =>
{
    var entry = entries.AddOrUpdate(
        key,
        _ => new Entry(key, write.Value, 1),
        (_, old) => new Entry(key, write.Value, old.Version + 1));
    return new Written(key, entry.Version);
});
app.Listen();

internal sealed record Entry(string Key, string Value, int Version);

internal sealed record Write(string Value);

internal sealed record Written(string Key, int Version);

[JsonSerializable(typeof(Entry))]
[JsonSerializable(typeof(Write))]
[JsonSerializable(typeof(Written))]
internal sealed partial class TinyJson : JsonSerializerContext;
