using System.Text.Json.Serialization;

internal sealed record Query(int MinWeekly, string ExcludedVenue, int Budget, int MarkupPct);

/// <summary>Values that are null are left out.</summary>
internal sealed record Report(string Owner, int GeneratedAt, int Panels, long Weekly, List<CountryGroup> Countries, List<NetworkSummary> Networks)
{
    public static Report Of(Catalogue catalogue, Query query)
    {
        var byCountry = new Dictionary<string, Dictionary<string, Dictionary<string, List<Item>>>>();
        var networks = new List<NetworkSummary>();
        foreach (var network in catalogue.Networks)
        {
            var panels = 0;
            var weekly = 0L;
            foreach (var site in network.Sites)
            {
                if (site.Venue == query.ExcludedVenue) continue;
                foreach (var panel in site.Panels)
                {
                    if (panel.Weekly < query.MinWeekly) continue;
                    panels++;
                    weekly += panel.Weekly;
                    GetOrAdd(GetOrAdd(GetOrAdd(byCountry, site.Address.Country), site.Address.City), site.Venue).Add(Item.Of(network, site, panel, query));
                }
            }
            networks.Add(new NetworkSummary(network.Id, network.Name, network.Contact.Email, network.Contact.Phone, network.Sites.Count, panels, weekly));
        }
        networks.Sort((a, b) => a.Weekly != b.Weekly ? b.Weekly.CompareTo(a.Weekly) : a.Id.CompareTo(b.Id));

        var countries = byCountry.OrderBy(entry => entry.Key, StringComparer.Ordinal).Select(entry => CountryGroup.Of(entry.Key, entry.Value)).ToList();
        return new Report(catalogue.Owner, catalogue.GeneratedAt, countries.Sum(c => c.Panels), countries.Sum(c => c.Weekly), countries, networks);
    }

    private static T GetOrAdd<T>(Dictionary<string, T> map, string key) where T : new()
    {
        if (!map.TryGetValue(key, out var value)) map[key] = value = new T();
        return value;
    }
}

internal sealed record CountryGroup(string Country, int Panels, long Weekly, List<CityGroup> Cities)
{
    public static CountryGroup Of(string country, Dictionary<string, Dictionary<string, List<Item>>> byCity)
    {
        var cities = byCity.OrderBy(entry => entry.Key, StringComparer.Ordinal).Select(entry => CityGroup.Of(entry.Key, entry.Value)).ToList();
        return new CountryGroup(country, cities.Sum(c => c.Panels), cities.Sum(c => c.Weekly), cities);
    }
}

internal sealed record CityGroup(string City, int Panels, long Weekly, List<VenueGroup> Venues)
{
    public static CityGroup Of(string city, Dictionary<string, List<Item>> byVenue)
    {
        var venues = byVenue.OrderBy(entry => entry.Key, StringComparer.Ordinal).Select(entry => VenueGroup.Of(entry.Key, entry.Value)).ToList();
        return new CityGroup(city, venues.Sum(v => v.Panels), venues.Sum(v => v.Weekly), venues);
    }
}

internal sealed record VenueGroup(string Venue, int Panels, long Weekly, int? LowestCpm, int? HighestCpm, List<Item> Items)
{
    public static VenueGroup Of(string venue, List<Item> items)
    {
        items.Sort((a, b) => a.Weekly != b.Weekly ? b.Weekly.CompareTo(a.Weekly) : string.CompareOrdinal(a.Id, b.Id));
        var weekly = 0L;
        int? lowest = null;
        int? highest = null;
        foreach (var item in items)
        {
            weekly += item.Weekly;
            var (morning, day, evening, night) = item.Cpm;
            foreach (var cpm in (ReadOnlySpan<int?>)[morning, day, evening, night])
            {
                if (cpm is not { } price) continue;
                lowest = Math.Min(lowest ?? price, price);
                highest = Math.Max(highest ?? price, price);
            }
        }
        return new VenueGroup(venue, items.Count, weekly, lowest, highest, items);
    }
}

internal sealed record Item(
    string Id, string? Title, int Network, string Site, string Street, string? Zip, int Lat, int Lon, int Width, int Height, Orientation Orientation, bool Audio,
    string? Since, int OpenHours, int Weekly, int BlockedMask, Cpms Cpm, List<string>? Tags, string? Photo, string? Notes)
{
    public static Item Of(Network network, Site site, Panel panel, Query query)
    {
        var (lat, lon) = site.Position;
        var (width, height) = panel.Size;
        var openHours = 0;
        foreach (var (opens, closes) in panel.Hours) openHours += closes - opens;
        var blockedMask = 0;
        foreach (var category in panel.Blocked) blockedMask |= 1 << category;
        // MaxBy takes the first of equals.
        var photo = panel.Photos?.MaxBy(p => p.Width * p.Height);
        return new Item(
            panel.Code, panel.Label, network.Id, site.Ref, site.Address.Street, site.Address.Zip, lat, lon, width, height,
            height > width ? Orientation.Portrait : Orientation.Landscape, panel.Audio, panel.Installed, openHours, panel.Weekly, blockedMask,
            Cpms.Of(panel.Rates, query), panel.Tags.Count > 0 ? panel.Tags : null, photo?.Url, site.Notes);
    }
}

[JsonConverter(typeof(NameConverter<Orientation>))]
internal enum Orientation { Portrait, Landscape }

internal readonly record struct Cpms(int? Morning, int? Day, int? Evening, int? Night)
{
    public static Cpms Of(List<Rate> rates, Query query)
    {
        var cpms = new Cpms();
        foreach (var (daypart, cpm, minSpend) in rates)
        {
            if (minSpend > query.Budget) continue;
            var price = cpm * (100 + query.MarkupPct) / 100;
            cpms = daypart switch
            {
                Daypart.Morning => cpms with { Morning = price },
                Daypart.Day => cpms with { Day = price },
                Daypart.Evening => cpms with { Evening = price },
                _ => cpms with { Night = price },
            };
        }
        return cpms;
    }
}

internal sealed record NetworkSummary(int Id, string Name, string Email, string? Phone, int Sites, int Panels, long Weekly);
