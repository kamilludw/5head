internal enum Status { Draft, Confirmed, Live, Cancelled }

internal sealed record Export(string Network, string ExportedAt, List<Screen> Screens);

internal sealed record Screen(
    string Code, string Name, Place Place, string Venue, Size Size, int FloorCents, int WeeklyImpressions, string? ClosedUntil,
    List<string> Tags, List<Booking> Bookings);

internal sealed record Place(string Country, string City, double Lat, double Lon);

internal sealed record Size(int Width, int Height);

/// <param name="From">A day, YYYY-MM-DD, as is <paramref name="To"/>; both are included.</param>
internal sealed record Booking(string Campaign, string Advertiser, Status Status, string From, string To, double Share, int CpmCents);
