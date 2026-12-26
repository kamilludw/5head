using FiveHead;

// The holes of a string are filled from left to right, which is the order of the draws.
internal static class Log
{
    private static readonly string[] Levels = ["DEBUG", "INFO", "WARN", "ERROR"];
    private static readonly string[] Currencies = ["EUR", "GBP", "SEK"];
    private static readonly string[] Domains = ["ads.example", "cdn.example.net", "media-hub.example", "play.example.org", "signs.example.com"];
    private static readonly string[] Words = [
        "api", "arcade", "assets", "bright", "corner", "creative", "daily", "feed", "harbour", "live", "lobby", "market",
        "metro", "north", "panel", "plan", "report", "screen", "station", "v2",
    ];

    public static string MakeLine(Rng rng) => $"{MakeDate(rng)} {Pick(rng, Levels)} {MakeText(rng)}\n";

    private static string Pick(Rng rng, string[] from) => from[rng.Below(from.Length)];

    private static string MakeText(Rng rng) => rng.Below(8) switch
    {
        0 => $"GET {MakeUrl(rng)} from {MakeIp(rng)} took {rng.Below(900)} ms",
        1 => $"bid {MakePrice(rng)} for {MakeIp(rng)} {MakeTag(rng)} {MakeTag(rng)}",
        2 => $"mail from {MakeEmail(rng)} to {MakeEmail(rng)} sent",
        3 => $"invoice {rng.Below(100_000)} total {MakePrice(rng)} due {MakeDate(rng)}",
        4 => $"player {MakeIp(rng)} restarted, version 4.{rng.Below(20)}.{rng.Below(100)} build {rng.Below(10_000)}",
        5 => $"redirect {MakePage(rng)} to {MakeUrl(rng)}",
        6 => $"skipped #{rng.Below(100)}, not a price: EUR {rng.Below(500)}, not an address: {rng.Below(1000)}@ or 1.2.3",
        _ => $"queue has {rng.Below(5000)} entries, {rng.Below(300)} screens are waiting",
    };

    private static string MakeDate(Rng rng) =>
        $"2026-{1 + rng.Below(12):00}-{1 + rng.Below(28):00}T{rng.Below(24):00}:{rng.Below(60):00}:{rng.Below(60):00}Z";

    private static string MakePage(Rng rng)
    {
        var page = $"{(rng.Below(5) == 0 ? "http" : "https")}://{Pick(rng, Words)}.{Pick(rng, Domains)}";
        var parts = 1 + rng.Below(3);
        for (var n = 0; n < parts; n++) page += $"/{Pick(rng, Words)}";
        return page;
    }

    private static string MakeUrl(Rng rng)
    {
        var page = MakePage(rng);
        var parameters = Enumerable.Range(0, 1 + rng.Below(4)).Select(_ => $"{Pick(rng, Words)}={rng.Below(1000)}");
        return $"{page}?{string.Join('&', parameters)}";
    }

    private static string MakeEmail(Rng rng) => $"{Pick(rng, Words)}{(rng.Below(2) == 0 ? '.' : '+')}{Pick(rng, Words)}@{Pick(rng, Domains)}";

    private static string MakePrice(Rng rng) => $"{Pick(rng, Currencies)} {rng.Below(5000)}.{rng.Below(100):00}";

    private static string MakeIp(Rng rng) => $"{rng.Below(300)}.{rng.Below(300)}.{rng.Below(300)}.{rng.Below(300)}";

    private static string MakeTag(Rng rng) => $"#{Pick(rng, Words)}_{rng.Below(20)}";
}
