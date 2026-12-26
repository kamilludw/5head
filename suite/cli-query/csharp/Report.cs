internal sealed record Report(string Network, string ExportedAt, Period Period, int Screens, int Bookings, long RevenueCents, List<ReportGroup> Groups);

internal sealed record Period(string From, string To);

internal sealed record ReportGroup(
    string Country, string Venue, int Screens, int Bookings, long Impressions, long RevenueCents, int Campaigns, List<string> Advertisers,
    List<ScreenResult> Top);

internal sealed record ScreenResult(string Code, string Name, string City, string Size, int Bookings, long RevenueCents);
