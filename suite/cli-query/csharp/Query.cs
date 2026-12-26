internal static class Query
{
    private const int MinWeekly = 5000;
    private const int MaxGroups = 40;
    private const int TopScreens = 3;

    private static readonly Period Period = new("2026-11-01", "2026-11-30");

    private sealed class Group(string country, string venue)
    {
        public string Country { get; } = country;
        public string Venue { get; } = venue;
        public int Bookings { get; set; }
        public long Impressions { get; set; }
        public long RevenueCents { get; set; }
        public HashSet<string> Campaigns { get; } = [];
        public HashSet<string> Advertisers { get; } = [];
        public List<ScreenResult> Screens { get; } = [];
    }

    public static Report MakeReport(Export export)
    {
        var groups = GroupScreens(export.Screens)
            .OrderByDescending(group => group.RevenueCents)
            .ThenBy(group => group.Country, StringComparer.Ordinal)
            .ThenBy(group => group.Venue, StringComparer.Ordinal)
            .ToList();
        return new Report(
            export.Network, export.ExportedAt, Period, groups.Sum(group => group.Screens.Count), groups.Sum(group => group.Bookings),
            groups.Sum(group => group.RevenueCents), groups.Take(MaxGroups).Select(ReportOn).ToList());
    }

    private static IEnumerable<Group> GroupScreens(List<Screen> screens)
    {
        var groups = new Dictionary<(string Country, string Venue), Group>();
        foreach (var screen in screens.Where(IsWanted))
        {
            var bookings = screen.Bookings.Where(booking => Counts(booking, screen)).ToList();
            if (bookings.Count == 0) continue;

            var key = (screen.Place.Country, screen.Venue);
            if (!groups.TryGetValue(key, out var group))
            {
                group = new Group(screen.Place.Country, screen.Venue);
                groups.Add(key, group);
            }
            var revenueCents = 0L;
            foreach (var booking in bookings)
            {
                var impressions = (long)(screen.WeeklyImpressions * booking.Share);
                group.Impressions += impressions;
                revenueCents += impressions * booking.CpmCents / 1000;
                group.Campaigns.Add(booking.Campaign);
                group.Advertisers.Add(booking.Advertiser);
            }
            group.Bookings += bookings.Count;
            group.RevenueCents += revenueCents;
            group.Screens.Add(new ScreenResult(
                screen.Code, screen.Name, screen.Place.City, $"{screen.Size.Width}x{screen.Size.Height}", bookings.Count, revenueCents));
        }
        return groups.Values;
    }

    private static bool IsWanted(Screen screen) =>
        screen.Place is { Lat: >= 45 and <= 62, Lon: >= -5 and <= 25 }
        && !screen.Tags.Contains("dimmed")
        && screen.WeeklyImpressions >= MinWeekly
        && (screen.ClosedUntil is null || string.CompareOrdinal(screen.ClosedUntil, Period.From) < 0);

    private static bool Counts(Booking booking, Screen screen) =>
        booking.Status is Status.Confirmed or Status.Live
        && string.CompareOrdinal(booking.From, Period.To) <= 0
        && string.CompareOrdinal(booking.To, Period.From) >= 0
        && booking.CpmCents >= screen.FloorCents;

    private static ReportGroup ReportOn(Group group) => new(
        group.Country, group.Venue, group.Screens.Count, group.Bookings, group.Impressions, group.RevenueCents, group.Campaigns.Count,
        group.Advertisers.Order(StringComparer.Ordinal).ToList(),
        group.Screens.OrderByDescending(screen => screen.RevenueCents).ThenBy(screen => screen.Code, StringComparer.Ordinal).Take(TopScreens).ToList());
}
