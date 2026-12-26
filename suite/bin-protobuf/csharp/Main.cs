using FiveHead;

const int Requests = 2048;
const int PerIteration = 16_000;
const ulong NowUs = 1_798_000_000_000_000;
var inputs = Inputs.Make(Requests);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var start = rng.Below(Requests);
    var hash = new Hash();
    for (var k = 0; k < PerIteration; k++)
    {
        var (request, trace) = inputs[(start + k) % Requests];
        request.ReceivedUs = NowUs + 60_000_000 * (ulong)i + 1000 * (ulong)k;
        var bytes = Encode(request, trace);
        hash.AddInt(bytes.Length);
        if (k % 32 == 31)
        {
            var at = rng.Below(bytes.Length);
            bytes[at] = (byte)rng.Below(256);
        }
        try
        {
            var decoded = Request.Read(new Reader(bytes));
            hash.AddInt(0);
            HashRequest(hash, decoded, withText: i % 8 == 7);
        }
        catch (DecodeException e)
        {
            hash.AddInt((int)e.Fault);
        }
    }
    return hash.Value;
});

static Span<byte> Encode(Request request, Trace trace)
{
    var writer = new Writer();
    request.Write(writer);
    trace.Write(writer);
    return writer.Written;
}

static void HashRequest(Hash hash, Request request, bool withText)
{
    var screen = request.Screen;
    hash.AddFloat(request.ReceivedUs);
    hash.AddInt(request.Test ? 1 : 0);
    hash.AddInt(screen.LatMicro);
    hash.AddInt(screen.LonMicro);
    hash.Add((uint)screen.Width);
    hash.Add((uint)screen.Height);
    hash.AddInt(request.Spots.Count);
    foreach (var spot in request.Spots)
    {
        hash.Add((uint)spot.Id);
        hash.AddFloat(spot.Floor);
        hash.AddFloat(spot.Impressions);
        hash.AddInt(spot.DurationsMs.Count);
        foreach (var duration in spot.DurationsMs) hash.Add((uint)duration);
        hash.AddInt(spot.Deals.Count);
        foreach (var deal in spot.Deals)
        {
            hash.AddFloat(deal.Price);
            hash.AddFloat(deal.BalanceMicros);
            if (withText) hash.AddString(deal.Id);
        }
    }
    hash.AddInt(request.BlockedCategories.Count);
    foreach (var category in request.BlockedCategories) hash.Add((uint)category);
    hash.AddInt(request.BlockedDomains.Count);
    if (!withText) return;
    foreach (var text in (ReadOnlySpan<string>)[request.Id, screen.Code, screen.Place, .. request.BlockedDomains]) hash.AddString(text);
    hash.AddBytes(screen.Token);
}
