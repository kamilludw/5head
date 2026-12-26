namespace FiveHead;

/// <summary>One digital screen in the fake inventory pool.</summary>
/// <param name="CloseHour">Exclusive; at most 24.</param>
/// <param name="BlockedCategories">Bit c is set if advertiser category c may not run here.</param>
public sealed record Screen(
    int Id, string Code, string Name, string Country, string City, double Lat, double Lon, string Venue, int Width, int Height,
    int FloorCents, int WeeklyImpressions, int OpenHour, int CloseHour, uint BlockedCategories, string[] Tags);

public static class Pool
{
    public const int CategoryCount = 24;
    public const int CityCount = 120;

    public static readonly string[] Countries = ["AT", "BE", "DK", "EE", "ES", "FI", "FR", "GB", "IE", "NL", "NO", "SE"];
    public static readonly string[] Venues = ["airport", "bus_shelter", "cafe", "cinema", "gym", "mall", "metro", "office", "petrol", "pub", "rail", "retail", "stadium", "street", "supermarket", "university"];
    public static readonly string[] Tags = ["24h", "accessible", "atrium", "audio", "bright", "canopy", "central", "corner", "curved", "dimmed", "double", "eyelevel", "food", "footfall", "heritage", "highway", "indoor", "landmark", "leisure", "night", "outdoor", "park", "premium", "queue", "riverside", "roadside", "school", "seaside", "station", "tourist", "transit", "weekend"];

    private static readonly (int Width, int Height)[] Sizes = [(1080, 1920), (1920, 1080), (768, 1366), (1280, 720), (2160, 3840)];
    private static readonly string[] Syllables = ["bar", "cor", "dun", "el", "fen", "gar", "hol", "ing", "jor", "kir", "lun", "mar", "nor", "os", "pel", "quin", "ros", "sund", "tor", "ul", "ver", "wick", "yar", "zel"];
    private static readonly string[] Streets = ["Harbour", "Station", "Market", "Church", "Mill", "Castle", "Bridge", "Garden", "King", "Queen", "North", "South"];

    private sealed record City(string Name, string Country, double Lat, double Lon);

    private static City[] MakeCities()
    {
        var rng = new Rng(7);
        var cities = new City[CityCount];
        for (var i = 0; i < cities.Length; i++)
        {
            var name = Syllables[rng.Below(24)] + Syllables[rng.Below(24)] + Syllables[rng.Below(24)];
            cities[i] = new City($"{char.ToUpperInvariant(name[0])}{name[1..]}-{i}", Countries[i % Countries.Length], 37 + rng.Float() * 28, -9 + rng.Float() * 38);
        }
        return cities;
    }

    /// <summary>The same pool in every language for the same count and seed.</summary>
    public static Screen[] Make(int count, uint seed)
    {
        var cities = MakeCities();
        var rng = new Rng(seed);
        var pool = new Screen[count];
        for (var i = 0; i < count; i++) pool[i] = MakeScreen(i + 1, cities, rng);
        return pool;
    }

    private static Screen MakeScreen(int id, City[] cities, Rng rng)
    {
        // Squaring skews screens towards the first cities.
        var u = rng.Float();
        var city = cities[(int)(u * u * CityCount)];
        var angle = rng.Float() * 6.283185307179586;
        var distance = rng.Float() * 0.15;
        var (width, height) = Sizes[rng.Below(5)];
        var openHour = rng.Below(4) == 0 ? 0 : 5 + rng.Below(4);
        // Arguments are evaluated from left to right, which is the order of the draws.
        return new Screen(
            id, $"SCR-{id:D6}", $"{Streets[rng.Below(12)]} Street {1 + rng.Below(300)}", city.Country, city.Name,
            city.Lat + distance * Maths.Sin(angle), city.Lon + distance * Maths.Cos(angle), Venues[rng.Below(16)], width, height,
            50 + rng.Below(1950), 500 + rng.Below(1000) * rng.Below(400), openHour, openHour == 0 ? 24 : 20 + rng.Below(5),
            rng.Next() & rng.Next() & rng.Next() & 0xffffff, MakeTags(rng));
    }

    private static string[] MakeTags(Rng rng)
    {
        var start = rng.Below(32);
        var tags = new string[rng.Below(5)];
        for (var k = 0; k < tags.Length; k++) tags[k] = Tags[(start + k * 7) % 32];
        return tags;
    }

    /// <summary>What to expect in each hour of the week, Monday 00:00 first; 0 while the screen is off.</summary>
    public static int[] HourlyImpressions(Screen screen)
    {
        var rng = new Rng((uint)screen.Id);
        var hours = new int[168];
        for (var h = 0; h < hours.Length; h++)
        {
            var hour = h % 24;
            if (hour < screen.OpenHour || hour >= screen.CloseHour) continue;
            var commute = hour is 8 or 17 ? 3 : 1;
            var weekend = h >= 120 ? 2 : 3;
            hours[h] = (int)((long)screen.WeeklyImpressions * commute * weekend * (50 + rng.Below(100)) / 50_000);
        }
        return hours;
    }

    public static void HashScreen(Hash hash, Screen s)
    {
        hash.AddInt(s.Id);
        foreach (var text in (ReadOnlySpan<string>)[s.Code, s.Name, s.Country, s.City, s.Venue]) hash.AddString(text);
        foreach (var tag in s.Tags) hash.AddString(tag);
        hash.AddFloat(s.Lat);
        hash.AddFloat(s.Lon);
        foreach (var n in (ReadOnlySpan<int>)[s.Width, s.Height, s.FloorCents, s.WeeklyImpressions, s.OpenHour, s.CloseHour]) hash.AddInt(n);
        hash.Add(s.BlockedCategories);
    }
}
