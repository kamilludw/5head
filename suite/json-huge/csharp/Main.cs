using System.Text.Json;
using FiveHead;

var source = JsonSerializer.SerializeToUtf8Bytes(Setup.MakeCatalogue(Pool.Make(8000, 1)), PlainJson.Catalogues.Catalogue);

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var query = new Query(rng.Below(100_000), Pool.Venues[rng.Below(16)], rng.Below(100_000), rng.Below(40));
    var catalogue = JsonSerializer.Deserialize(source, CatalogueJson.Default.Catalogue) ?? throw new JsonException("no catalogue");
    var hash = new Hash();
    var text = JsonSerializer.SerializeToUtf8Bytes(Report.Of(catalogue, query), PlainJson.Reports.Report);
    if (i % 8 == 7) hash.AddBytes(text);
    else hash.AddInt(text.Length);
    return hash.Value;
});

internal static class Setup
{
    private const int SitesPerNetwork = 160;

    private static readonly string[] Networks = ["Nordlicht Außenwerbung", "Café Média", "Gebrüder \"Groß\" & Söhne", "Österreich Plakat", "Señal Urbana", "Tromsø Skjerm", "Big Screen 🎬 Co", "Škoda & Čapek"];
    private static readonly string[] Labels = ["Foyer – north", "Główne wejście", "Lift \"B\"", "Quai n° 4", "Food court ☕", "Übergang Süd", "Rolltreppe ↑", "Kassen 1/2"];
    private static readonly string[] Notes = ["Ring \"Haus C\",\nthen ask for Zoë.", "Path: C:\\signage\\player", "Ladder needed\t(3 m)", "Clé à la réception", "Gate closes at 18:00", "Пропуск нужен"];

    // Arguments are evaluated from left to right, which is the order of the draws.
    public static Catalogue MakeCatalogue(Screen[] pool)
    {
        var rng = new Rng(2);
        var networks = pool.Chunk(SitesPerNetwork).Select((screens, n) => new Network(
            n + 1, $"{Pick(rng, Networks)} {n + 1}",
            new Contact($"sales{n + 1}@example.com", rng.Below(3) != 0 ? $"+00 {100_000 + rng.Below(900_000)}" : null),
            [.. screens.Select(screen => MakeSite(rng, screen))]));
        return new Catalogue("Überblick \"Alles\" \\ Tout", 1_798_000_000, [.. networks]);
    }

    private static Site MakeSite(Rng rng, Screen s) => new(
        $"SITE-{s.Id}", new Address(s.Name, rng.Below(4) != 0 ? $"{10_000 + rng.Below(90_000)}" : null, s.City, s.Country), s.Venue,
        new Pair((int)Math.Floor(s.Lat * 1_000_000), (int)Math.Floor(s.Lon * 1_000_000)), rng.Below(3) == 0 ? Pick(rng, Notes) : null,
        MakeList(1 + rng.Below(3), number => MakePanel(rng, s, $"{s.Code}-{number}")));

    private static Panel MakePanel(Rng rng, Screen s, string code) => new(
        code, rng.Below(3) != 0 ? Pick(rng, Labels) : null, new Pair(s.Width, s.Height), rng.Below(5) == 0,
        rng.Below(4) != 0 ? $"20{10 + rng.Below(16)}-0{1 + rng.Below(9)}-{10 + rng.Below(19)}" : null,
        MakeList(7, _ => new Pair(rng.Below(9), 18 + rng.Below(7))), MakeRates(rng, s), s.WeeklyImpressions + rng.Below(50_000),
        MakeList(rng.Below(5), _ => rng.Below(24)), [.. s.Tags],
        rng.Below(3) != 0 ? MakeList(1 + rng.Below(3), number => MakePhoto(rng, code, number)) : null);

    private static List<Rate> MakeRates(Rng rng, Screen s)
    {
        var dayparts = Enum.GetValues<Daypart>().Where(_ => rng.Below(4) != 0).ToList();
        return dayparts.ConvertAll(daypart => new Rate(daypart, s.FloorCents + rng.Below(1500), rng.Below(2) != 0 ? rng.Below(200_000) : null));
    }

    private static Photo MakePhoto(Rng rng, string code, int number) => new(
        $"https://img.example.com/{code}/{number}.jpg?v={rng.Below(1000)}", 400 * (1 + rng.Below(4)), 300 * (1 + rng.Below(4)));

    /// <summary>Items for the numbers from 1 to <paramref name="count"/>.</summary>
    private static List<T> MakeList<T>(int count, Func<int, T> make) => [.. Enumerable.Range(1, count).Select(make)];

    private static string Pick(Rng rng, string[] from) => from[rng.Below(from.Length)];
}
