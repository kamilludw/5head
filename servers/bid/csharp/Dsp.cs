using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;

namespace FiveHead.Servers.Bid;

internal sealed class Dsp(int index, Uri url, HttpClient http)
{
    private static readonly MediaTypeHeaderValue Json = new("application/json");

    public Breaker Breaker { get; } = new();

    public async Task<Outcome> AskAsync(byte[] payload, long floorCents, CancellationToken cancellationToken)
    {
        var outcome = await CallAsync(payload, floorCents, cancellationToken);
        Breaker.Record(succeeded: outcome is not Outcome.Failure);
        return outcome;
    }

    private async Task<Outcome> CallAsync(byte[] payload, long floorCents, CancellationToken cancellationToken)
    {
        try
        {
            using var content = new ByteArrayContent(payload) { Headers = { ContentType = Json } };
            using var response = await http.PostAsync(url, content, cancellationToken);
            if (response.StatusCode == HttpStatusCode.NoContent) return new Outcome.NoBid();
            if (response.StatusCode != HttpStatusCode.OK) return new Outcome.Failure();
            var answer = JsonSerializer.Deserialize(await response.Content.ReadAsByteArrayAsync(cancellationToken), BidJson.Default.Answer);
            if (answer is null) return new Outcome.Failure();
            return answer.PriceCents < floorCents ? new Outcome.NoBid() : new Outcome.Bid(index, answer.AdId, answer.PriceCents);
        }
        catch (Exception error) when (error is HttpRequestException or OperationCanceledException or JsonException)
        {
            return new Outcome.Failure();
        }
    }
}

/// <summary>Opens for a second after ten failures in a row.</summary>
internal sealed class Breaker
{
    private const int FailuresToOpen = 10;
    private const long OpenForMs = 1000;

    private readonly Lock gate = new();
    private int failures;
    private long openUntilMs;

    public bool IsClosed
    {
        get
        {
            lock (gate) return Environment.TickCount64 >= openUntilMs;
        }
    }

    public void Record(bool succeeded)
    {
        lock (gate)
        {
            failures = succeeded ? 0 : failures + 1;
            if (failures >= FailuresToOpen) openUntilMs = Environment.TickCount64 + OpenForMs;
        }
    }
}
