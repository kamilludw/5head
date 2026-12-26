internal static class Translator
{
    private const long MinTimeoutMs = 80;
    private const long NetworkMarginMs = 20;
    private const long DefaultFloorMicros = 500_000;

    public static Reply Translate(byte[] text, long receivedAt)
    {
        if (BidRequest.Parse(text) is not { } request) return new Rejection(null, Reason.Malformed);
        if (request.Id is not { } id) return new Rejection(null, Reason.MissingId);
        if (request.Dooh is not { Id: { } code } dooh) return new Rejection(id, Reason.MissingScreen);
        var timeout = request.Tmax ?? 300;
        if (timeout < MinTimeoutMs) return new Rejection(id, Reason.TimeoutTooShort);
        if (AuctionOf(request.At ?? 2) is not { } auction) return new Rejection(id, Reason.UnsupportedAuction);
        var currency = request.Cur is [var first, ..] ? first : "EUR";
        if (EurRate(currency) is null) return new Rejection(id, Reason.UnsupportedCurrency);
        if (dooh.Venuetype?.Select(VenueOf).FirstOrDefault(name => name is not null) is not { } venue) return new Rejection(id, Reason.UnknownVenue);

        var device = request.Device;
        var size = SizeOf(device?.W, device?.H);
        var spots = new List<Spot>();
        foreach (var imp in request.Imp ?? [])
        {
            if (MakeSpot(imp, auction, currency, receivedAt) is not { } spot) continue;
            spots.Add(spot);
            size ??= imp.Video is { } video ? SizeOf(video.W, video.H) : SizeOf(imp.Banner?.W, imp.Banner?.H);
        }
        if (spots.Count == 0) return new Rejection(id, Reason.NoUsableSpot);

        var geo = device?.Geo;
        return new PartnerRequest(
            id, receivedAt, receivedAt + timeout - NetworkMarginMs, auction, "EUR", request.Test == 1,
            new PartnerScreen(code, dooh.Name, dooh.Publisher?.Id, venue, CountryOf(geo?.Country), geo?.City, geo?.Lat, geo?.Lon, size?.Resolution, size?.Orientation),
            spots,
            new Blocked([.. (request.Bcat ?? []).Select(CategoryOf).OfType<string>().Distinct()], request.Badv ?? []),
            [.. (request.Source?.Schain?.Nodes ?? []).Select(node => $"{node.Asi}/{node.Sid}")],
            new Totals(spots.Count, spots.Sum(spot => spot.ImpressionsMilli), spots.Sum(spot => Scale(spot.FloorMicros, spot.ImpressionsMilli))));
    }

    /// <summary>Null if the spot is not usable.</summary>
    private static Spot? MakeSpot(Imp imp, Auction auction, string currency, long receivedAt)
    {
        var (media, mimes, shortest, longest) = imp switch
        {
            { Video: { } video } => (Media.Video, video.Mimes, video.Minduration ?? 5, video.Maxduration ?? 15),
            { Banner: { } banner } => (Media.Image, banner.Mimes, 5, 15),
            _ => (default, null, 0, 0),
        };
        if (mimes is null || EurRate(imp.Bidfloorcur ?? currency) is not { } rate || imp.Bidfloor < 0 || shortest > longest) return null;
        var floor = imp.Bidfloor is { } price ? Scale(price, rate) : DefaultFloorMicros;
        var deals = (imp.Pmp?.Deals ?? []).ConvertAll(deal => new PartnerDeal(
            deal.Id, deal.Bidfloor is { } dealPrice ? Scale(dealPrice, rate) : floor,
            deal.At is { } at ? AuctionOf(at) ?? auction : auction, deal.Wseat ?? []));
        return new Spot(
            imp.Id, media, mimes, [shortest, longest], floor, imp.Qty?.Multiplier ?? 1000,
            imp.Dt is { } seconds ? seconds * 1000 : receivedAt + 60_000, imp.Pmp?.PrivateAuction != 1, deals);
    }

    private static (string Resolution, Orientation Orientation)? SizeOf(long? width, long? height)
    {
        if (width is not { } w || height is not { } h) return null;
        return ($"{w}x{h}", h > w ? Orientation.Portrait : Orientation.Landscape);
    }

    /// <summary>a * b / 1,000,000, rounded down for positive numbers.</summary>
    private static long Scale(long a, long b) => a * b / 1_000_000;

    private static Auction? AuctionOf(long code) => code switch
    {
        1 => Auction.FirstPrice,
        2 => Auction.SecondPrice,
        3 => Auction.Fixed,
        _ => null,
    };

    private static long? EurRate(string currency) => currency switch
    {
        "EUR" => 1_000_000,
        "GBP" => 1_172_000,
        "DKK" => 134_000,
        "NOK" => 85_300,
        "SEK" => 88_100,
        _ => null,
    };

    private static string? VenueOf(string name) => name switch
    {
        "transit.airports" => "airport",
        "transit.buses.shelter" => "bus_shelter",
        "transit.subway" => "metro",
        "transit.train_stations" => "rail",
        "retail.gas_stations" => "petrol",
        "retail.grocery" => "supermarket",
        "retail.malls" => "mall",
        "retail.convenience" => "retail",
        "outdoor.urban_panels" => "street",
        "health.gyms" => "gym",
        "education.colleges" => "university",
        "office.lobbies" => "office",
        "leisure.bars" => "pub",
        "leisure.cafes" => "cafe",
        "leisure.cinemas" => "cinema",
        "leisure.stadiums" => "stadium",
        _ => null,
    };

    private static string? CountryOf(string? code) => code switch
    {
        "AUT" => "AT",
        "BEL" => "BE",
        "DNK" => "DK",
        "EST" => "EE",
        "ESP" => "ES",
        "FIN" => "FI",
        "FRA" => "FR",
        "GBR" => "GB",
        "IRL" => "IE",
        "NLD" => "NL",
        "NOR" => "NO",
        "SWE" => "SE",
        _ => null,
    };

    /// <summary>By the part before the dash.</summary>
    private static string? CategoryOf(string code)
    {
        var dash = code.IndexOf('-');
        return code.AsSpan(0, dash == -1 ? code.Length : dash) switch
        {
            "IAB7" => "health",
            "IAB8" => "alcohol",
            "IAB9" => "gambling",
            "IAB11" => "politics",
            "IAB14" => "dating",
            "IAB23" => "religion",
            "IAB25" => "adult",
            _ => null,
        };
    }
}
