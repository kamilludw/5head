using System.Text.Json;
using FiveHead.Servers;
using FiveHead.Servers.Bid;

var app = Service.Create(args, BidJson.Default);
var deadline = TimeSpan.FromMilliseconds(app.Configuration.GetValue("DEADLINE_MS", 50));
var urls = app.Configuration.GetValue("DSPS", "").Split(',', StringSplitOptions.RemoveEmptyEntries);
using var http = new HttpClient();
var dsps = urls.Select((url, index) => new Dsp(index, new Uri(url), http)).ToList();

app.MapPost("/bid", async (BidRequest request) =>
{
    using var timeout = new CancellationTokenSource(deadline);
    var payload = JsonSerializer.SerializeToUtf8Bytes(request, BidJson.Default.BidRequest);
    var asked = dsps.Where(dsp => dsp.Breaker.IsClosed).ToList();
    var outcomes = await Task.WhenAll(asked.Select(dsp => dsp.AskAsync(payload, request.FloorCents, timeout.Token)));
    return Settlement.Of(request, outcomes, skipped: dsps.Count - asked.Count);
});
app.Listen();
