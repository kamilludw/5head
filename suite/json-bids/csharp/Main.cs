using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using FiveHead;

const int Count = 4096;

var setup = new Rng(3);
var requests = Array.ConvertAll(Pool.Make(Count, 1), screen => Requests.Make(setup, screen));

Bench.Run(args, i =>
{
    var hash = new Hash();
    var start = new Rng((uint)i).Below(Count);
    for (var k = 0; k < 3000; k++)
    {
        var reply = Translator.Translate(requests[(start + k) % Count], Requests.Now + 60_000L * i + k).ToUtf8Json();
        if (i % 8 == 7) hash.AddBytes(reply);
        else hash.AddInt(reply.Length);
    }
    return hash.Value;
});

internal static class Requests
{
    public const long Now = 1_798_000_000_000;

    private const string UserAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Player/8.2";

    private static readonly string[] CountryCodes = ["AUT", "BEL", "DNK", "EST", "ESP", "FIN", "FRA", "GBR", "IRL", "NLD", "NOR", "SWE"];

    /// <summary>In the order of the pool's venues.</summary>
    private static readonly string[] VenueTypes =
    [
        "transit.airports", "transit.buses.shelter", "leisure.cafes", "leisure.cinemas", "health.gyms", "retail.malls", "transit.subway", "office.lobbies",
        "retail.gas_stations", "leisure.bars", "transit.train_stations", "retail.convenience", "leisure.stadiums", "outdoor.urban_panels", "retail.grocery", "education.colleges",
    ];

    private static readonly string[] Categories = ["IAB7-39", "IAB7-42", "IAB8-5", "IAB8-18", "IAB9-7", "IAB11-4", "IAB14-1", "IAB23", "IAB25-3", "IAB26", "IAB24"];
    private static readonly string[] Currencies = ["EUR", "GBP", "DKK", "NOK", "SEK"];
    private static readonly string[] Publishers = ["Café Média", "Nordlicht \"Außen\"", "Señal & Co", "Big Screen 🎬"];

    private static readonly JsonSerializerOptions Relaxed = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>The ten ways in which one request in ten is broken.</summary>
    private enum Defect { None, Cut, Type, Id, Dooh, Tmax, At, Cur, Venue, Imp, Media }

    /// <summary>One request as UTF-8.</summary>
    public static byte[] Make(Rng rng, Screen s)
    {
        var defect = rng.Below(10) == 0 ? (Defect)(1 + rng.Below(10)) : Defect.None;
        // Members are drawn in the order in which they are written.
        var request = Compact(new JsonObject
        {
            ["at"] = defect == Defect.At ? 7 : Maybe(rng, () => 1 + rng.Below(3)),
            ["badv"] = Maybe(rng, () => MakeArray(rng.Below(6), _ => $"brand{rng.Below(500)}.example")),
            ["bcat"] = Maybe(rng, () => MakeArray(rng.Below(8), _ => Pick(rng, Categories))),
            ["cur"] = defect == Defect.Cur ? new JsonArray("XBT") : Maybe(rng, () => new JsonArray(Pick(rng, Currencies), "USD")),
            ["device"] = rng.Below(8) != 0 ? MakeDevice(rng, s) : null,
            ["dooh"] = defect != Defect.Dooh ? MakeDooh(rng, s, defect == Defect.Venue) : null,
            ["id"] = defect != Defect.Id ? MakeId(rng) : null,
            ["imp"] = MakeArray(defect == Defect.Imp ? 0 : 1 + rng.Below(4), n => MakeImp(rng, s, n + 1, defect == Defect.Media)),
            ["regs"] = new JsonObject { ["coppa"] = 0, ["ext"] = new JsonObject { ["gdpr"] = rng.Below(2) }, ["gpp_sid"] = new JsonArray(2, 6) },
            ["source"] = Maybe(rng, () => MakeSource(rng)),
            ["test"] = Maybe(rng, () => rng.Below(2)),
            ["tmax"] = defect switch
            {
                Defect.Tmax => 40,
                Defect.Type => "120",
                _ => Maybe(rng, () => 100 + rng.Below(400)),
            },
        });
        // Every encoder escapes characters outside the BMP.
        var text = Encoding.UTF8.GetBytes(request.ToJsonString(Relaxed).Replace(@"\uD83C\uDFAC", "🎬", StringComparison.Ordinal));
        return defect == Defect.Cut ? text[..^1] : text;
    }

    private static JsonObject MakeDevice(Rng rng, Screen s) => Compact(new JsonObject
    {
        ["devicetype"] = 8,
        ["geo"] = Maybe(rng, () => new JsonObject
        {
            ["city"] = s.City,
            ["country"] = CountryCodes[Pool.Countries.IndexOf(s.Country)],
            ["lat"] = (long)Math.Floor(s.Lat * 1_000_000),
            ["lon"] = (long)Math.Floor(s.Lon * 1_000_000),
            ["type"] = 1,
        }),
        ["h"] = s.Height,
        ["ifa"] = MakeId(rng),
        ["ip"] = $"10.{rng.Below(256)}.{rng.Below(256)}.{rng.Below(256)}",
        ["os"] = "Linux",
        ["ua"] = UserAgent,
        ["w"] = s.Width,
    });

    private static JsonObject MakeDooh(Rng rng, Screen s, bool unknownVenue) => new()
    {
        ["domain"] = "screens.example.com",
        ["id"] = s.Code,
        ["name"] = s.Name,
        ["publisher"] = new JsonObject { ["id"] = $"pub-{rng.Below(200)}", ["name"] = Pick(rng, Publishers) },
        ["venuetype"] = unknownVenue ? new JsonArray("space.station") : new JsonArray("partner.custom", VenueTypes[Pool.Venues.IndexOf(s.Venue)]),
        ["venuetypetax"] = 1,
    };

    private static JsonObject MakeSource(Rng rng) => new()
    {
        ["fd"] = 1,
        ["schain"] = new JsonObject
        {
            ["complete"] = 1,
            ["nodes"] = MakeArray(1 + rng.Below(3), n => new JsonObject { ["asi"] = $"ssp{n}.example", ["hp"] = 1, ["sid"] = $"{rng.Below(100_000)}" }),
            ["ver"] = "1.0",
        },
        ["tid"] = MakeId(rng),
    };

    private static JsonObject MakeImp(Rng rng, Screen s, int number, bool withoutMedia)
    {
        var isBanner = !withoutMedia && rng.Below(3) == 0;
        var isVideo = !withoutMedia && !isBanner;
        return Compact(new JsonObject
        {
            ["banner"] = isBanner ? new JsonObject { ["h"] = s.Height, ["mimes"] = new JsonArray("image/jpeg", "image/png"), ["w"] = s.Width } : null,
            ["bidfloor"] = Maybe(rng, () => rng.Below(20_000_000) - 500_000),
            ["bidfloorcur"] = Maybe(rng, () => Pick(rng, Currencies)),
            ["dt"] = Maybe(rng, () => Now / 1000 + rng.Below(600)),
            ["id"] = $"{number}",
            ["instl"] = 1,
            ["pmp"] = Maybe(rng, () => new JsonObject { ["deals"] = MakeArray(1 + rng.Below(3), _ => MakeDeal(rng)), ["private_auction"] = rng.Below(2) }),
            ["qty"] = Maybe(rng, () => new JsonObject { ["multiplier"] = 100 + rng.Below(20_000), ["sourcetype"] = 1 }),
            ["secure"] = 1,
            ["video"] = isVideo ? MakeVideo(rng, s) : null,
        });
    }

    private static JsonObject MakeVideo(Rng rng, Screen s) => Compact(new JsonObject
    {
        ["h"] = s.Height,
        ["maxduration"] = Maybe(rng, () => 10 + rng.Below(20)),
        ["mimes"] = new JsonArray("video/mp4", "video/webm"),
        ["minduration"] = Maybe(rng, () => 3 + rng.Below(9)),
        ["protocols"] = new JsonArray(2, 3, 5, 6),
        ["w"] = s.Width,
    });

    private static JsonObject MakeDeal(Rng rng) => Compact(new JsonObject
    {
        ["at"] = Maybe(rng, () => 1 + rng.Below(3)),
        ["bidfloor"] = Maybe(rng, () => rng.Below(20_000_000)),
        ["id"] = $"deal-{rng.Below(5000)}",
        ["wseat"] = Maybe(rng, () => MakeArray(1 + rng.Below(3), _ => $"seat-{rng.Below(90)}")),
    });

    private static string MakeId(Rng rng) => string.Join('-', Enumerable.Range(0, 4).Select(_ => 10_000_000 + rng.Below(90_000_000)));

    private static string Pick(Rng rng, string[] from) => from[rng.Below(from.Length)];

    /// <summary>Null every second time on average.</summary>
    private static JsonNode? Maybe(Rng rng, Func<JsonNode> value) => rng.Below(2) == 0 ? value() : null;

    private static JsonArray MakeArray(int count, Func<int, JsonNode> item) => [.. Enumerable.Range(0, count).Select(item)];

    /// <summary>Removes the members that are null.</summary>
    private static JsonObject Compact(JsonObject members)
    {
        foreach (var (name, _) in members.Where(member => member.Value is null).ToList()) members.Remove(name);
        return members;
    }
}
