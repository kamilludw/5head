using FiveHead;

internal sealed record Request(Screen Screen, int MaxBitrate, string Url);

internal static class AdServer
{
    private static readonly string[] Systems = ["Ad Relay", "Bits & Bids", "Réseau d'écrans", "Open <Screen> Exchange"];
    private static readonly string[] Titles =
    [
        "Summer \"sale\": 20% off",
        "Café & bar",
        "Nybagt brød <hver dag>",
        "L'été arrive",
        "Kaffee für 2 €",
        "Grand opening 🎉 on Friday",
        "Winter tyres",
        "Zażółć gęślą jaźń",
    ];
    private static readonly string[] Advertisers = ["Bakery", "Corner Café", "Møbler & Lys", "Tyres > Wheels", "City Zoo", "Farmer's Market"];
    private static readonly string[] Events = ["start", "firstQuartile", "midpoint", "thirdQuartile", "complete"];
    private static readonly int[] Lengths = [10, 15, 20, 30];
    private static readonly string[] Types = ["video/mp4", "video/mp4", "video/webm", "image/jpeg"];
    private static readonly (int Width, int Height)[] Sizes =
        [(1080, 1920), (1920, 1080), (768, 1366), (1366, 768), (1280, 720), (540, 960), (2160, 3840), (3840, 2160)];

    /// <summary>Puts the documents of one chain on the server.</summary>
    public static Request Publish(Dictionary<string, string> server, Rng rng, Screen[] pool, int chain, int round)
    {
        string UrlOf(int hop) => $"https://ads.example/v?chain={chain}&hop={hop}&t={round}";

        var screen = Pick(rng, pool);
        var maxBitrate = 4000 + rng.Below(8000);
        var wrappers = rng.Below(4);
        if (rng.Below(50) == 0) wrappers = 7;
        var flaw = rng.Below(40);
        for (var hop = 0; hop <= wrappers; hop++)
        {
            var isLast = hop == wrappers;
            var ad = DrawAd(rng, chain, hop, isLast ? null : UrlOf(hop + 1));
            var style = new Style(Cdata: rng.Below(2) == 0, References: rng.Below(2) == 0);
            var xml = AdWriter.Write(isLast && flaw == 1 ? null : ad, style);
            if (!isLast) server[UrlOf(hop)] = xml;
            else if (flaw != 0) server[UrlOf(hop)] = Damage(xml, flaw);
        }
        return new Request(screen, maxBitrate, UrlOf(0));
    }

    private static T Pick<T>(Rng rng, T[] from) => from[rng.Below(from.Length)];

    private static string TrackUrl(Rng rng, string kind, string id) => $"https://track.example/{kind}?ad={id}&r={rng.Next():x}";

    /// <param name="next">The URL a wrapper points to; null for an inline ad.</param>
    private static Ad DrawAd(Rng rng, int chain, int hop, string? next)
    {
        var id = $"{chain}-{hop}";
        var system = Pick(rng, Systems);
        var errors = Enumerable.Range(0, rng.Below(2)).Select(_ => TrackUrl(rng, "error", id) + "&code=[ERRORCODE]").ToList();
        var impressions = Enumerable.Range(0, 1 + rng.Below(3)).Select(_ => TrackUrl(rng, "impression", id)).ToList();
        var trackings = Events.Select(name => new Tracking(name, TrackUrl(rng, name, id))).ToList();
        if (next is not null)
        {
            return new Ad(id, system, errors, impressions, new Linear { Trackings = trackings }, new Wrapper(next, rng.Below(20) != 0));
        }
        var inline = new Inline(Pick(rng, Titles), Pick(rng, Advertisers), 50 + rng.Below(5000));
        var linear = new Linear
        {
            Seconds = Pick(rng, Lengths),
            ClickThrough = TrackUrl(rng, "click", id),
            Trackings = trackings,
            Media = Enumerable.Range(0, 6 + rng.Below(8)).Select(k => DrawMedia(rng, $"https://cdn.example/{chain}/{k}")).ToList(),
        };
        return new Ad(id, system, errors, impressions, linear, inline);
    }

    private static Media DrawMedia(Rng rng, string url)
    {
        var kind = Pick(rng, Types);
        var streaming = rng.Below(5) == 0;
        var (width, height) = Pick(rng, Sizes);
        return new Media(kind, streaming, width, height, 500 + rng.Below(100) * 100, $"{url}?w={width}&h={height}");
    }

    private static string Damage(string xml, int flaw) => flaw switch
    {
        2 => xml[..xml.LastIndexOf("</Creative>", StringComparison.Ordinal)],
        3 => ReplaceFirst(xml, "</AdSystem>", "</AdSytem>"),
        4 => ReplaceFirst(xml, "<AdSystem>", "<AdSystem>&nbsp;"),
        5 => ReplaceFirst(xml, "bitrate=\"", "bitrate=\"x"),
        _ => xml,
    };

    private static string ReplaceFirst(string text, string old, string replacement)
    {
        var at = text.IndexOf(old, StringComparison.Ordinal);
        return $"{text.AsSpan(0, at)}{replacement}{text.AsSpan(at + old.Length)}";
    }
}
