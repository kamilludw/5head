using System.Globalization;
using FiveHead;

internal readonly record struct Rejects(int Unreadable, int Forged, int Unknown)
{
    public static Rejects operator +(Rejects a, Rejects b) => new(a.Unreadable + b.Unreadable, a.Forged + b.Forged, a.Unknown + b.Unknown);
}

internal sealed record Batch<T>(List<T> Plays, Rejects Rejects);

internal sealed record Play(int Id, int Time, string Screen, string Campaign, int ShownMs, bool IsOk, string Signature)
{
    public static Batch<Play> ParseBlock(string text, int block)
    {
        var plays = new List<Play>();
        var unreadable = 0;
        foreach (var (n, line) in text.Split('\n').Index())
        {
            if (Parse(line, block * Log.BlockLines + n) is { } play) plays.Add(play);
            else unreadable++;
        }
        return new Batch<Play>(plays, new Rejects(unreadable, 0, 0));
    }

    private static Play? Parse(string line, int id)
    {
        if (line.Split('|') is not [var timeText, var screen, var campaign, var shownText, ("ok" or "failed") and var status, { Length: 8 } signature]) return null;
        if (!TryParseWhole(timeText, out var time) || !TryParseWhole(shownText, out var shownMs)) return null;
        return new Play(id, time, screen, campaign, shownMs, status == "ok", signature);
    }

    private static bool TryParseWhole(string text, out int number) =>
        int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out number);
}

internal sealed record EnrichedPlay(
    int Id, int Time, string Screen, string Campaign, string Advertiser, string Country, string Venue, string Daypart,
    bool IsQualified, int Impressions, int RevenueCents);

/// <summary>What plays are looked up in.</summary>
internal sealed class Tables
{
    private static readonly string[] Advertisers = [
        "Burger Barn", "City Theatre", "Fjord Water", "Lumen Energy", "Nordic Air",
        "Oak Bank", "Pixel Phones", "Swift Parcels", "Tiger Cola", "Vela Optics"];
    private static readonly string[] Dayparts = ["night", "morning", "day", "evening"];

    private readonly Dictionary<string, (Screen Screen, int[] Hourly)> screens;
    private readonly Dictionary<string, Campaign> campaigns = [];

    public Tables(Screen[] pool)
    {
        screens = pool.ToDictionary(screen => screen.Code, screen => (screen, Pool.HourlyImpressions(screen)));
        var rng = new Rng(2);
        for (var n = 0; n < Log.Campaigns; n++)
        {
            campaigns[Log.CampaignName(n)] = new Campaign(Advertisers[rng.Below(Advertisers.Length)], 200 + rng.Below(1800), 2000 + rng.Below(6000));
        }
    }

    public Batch<EnrichedPlay> Enrich(Batch<Play> batch)
    {
        var plays = new List<EnrichedPlay>();
        var (forged, unknown) = (0, 0);
        foreach (var play in batch.Plays)
        {
            if (Log.FormatSignature(Log.Sign(play.Screen, play.Campaign, play.Time, play.ShownMs)) != play.Signature)
            {
                forged++;
                continue;
            }
            if (!screens.TryGetValue(play.Screen, out var at) || !campaigns.TryGetValue(play.Campaign, out var terms))
            {
                unknown++;
                continue;
            }
            // 1970 began on a Thursday; the week of the table begins on Monday.
            var hour = (play.Time / 3600 + 72) % 168;
            var impressions = at.Hourly[hour] * play.ShownMs / 60_000;
            var isQualified = play.IsOk && play.ShownMs >= terms.MinShownMs;
            plays.Add(new EnrichedPlay(
                play.Id, play.Time, play.Screen, play.Campaign, terms.Advertiser, at.Screen.Country, at.Screen.Venue, Dayparts[hour % 24 / 6],
                isQualified, impressions, isQualified ? impressions * terms.CpmCents / 1000 : 0));
        }
        return new Batch<EnrichedPlay>(plays, batch.Rejects with { Forged = forged, Unknown = unknown });
    }

    private sealed record Campaign(string Advertiser, int CpmCents, int MinShownMs);
}

internal sealed class PlaceTotals
{
    public int Plays { get; private set; }
    public int Qualified { get; private set; }
    public int Impressions { get; private set; }
    public int RevenueCents { get; private set; }

    public void Add(EnrichedPlay play)
    {
        Plays++;
        if (play.IsQualified) Qualified++;
        Impressions += play.Impressions;
        RevenueCents += play.RevenueCents;
    }
}

internal sealed class CampaignTotals(EnrichedPlay first)
{
    public string Advertiser { get; } = first.Advertiser;
    public int Plays { get; private set; }
    public int RevenueCents { get; private set; }
    public HashSet<string> Screens { get; } = [];
    public EnrichedPlay Last { get; private set; } = first;

    public void Add(EnrichedPlay play)
    {
        Plays++;
        RevenueCents += play.RevenueCents;
        Screens.Add(play.Screen);
        if (play.Time > Last.Time || play.Time == Last.Time && play.Id > Last.Id) Last = play;
    }
}

internal sealed class Totals
{
    public Rejects Rejects { get; private set; }
    public Dictionary<string, PlaceTotals> Places { get; } = [];
    public Dictionary<string, CampaignTotals> Campaigns { get; } = [];

    public void Add(Batch<EnrichedPlay> batch)
    {
        Rejects += batch.Rejects;
        foreach (var play in batch.Plays)
        {
            var key = $"{play.Country}/{play.Venue}/{play.Daypart}";
            if (!Places.TryGetValue(key, out var place)) Places[key] = place = new PlaceTotals();
            place.Add(play);
            if (!Campaigns.TryGetValue(play.Campaign, out var campaign)) Campaigns[play.Campaign] = campaign = new CampaignTotals(play);
            campaign.Add(play);
        }
    }
}
