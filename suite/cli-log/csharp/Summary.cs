using System.Globalization;
using System.Text;

internal sealed class Summary
{
    private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
    private static readonly int[] Percentiles = [50, 90, 95, 99, 100];

    private readonly Dictionary<Status, int> statuses = [];
    private readonly int[] playsPerHour = new int[24];
    private readonly List<int> loadsMs = [];
    private readonly Dictionary<string, ScreenStats> screens = [];
    private readonly Dictionary<string, CampaignStats> campaigns = [];
    private int lines;
    private int unreadable;

    private sealed class ScreenStats(string name)
    {
        public string Name { get; } = name;
        public int Plays { get; set; }
        public int Failed { get; set; }
        public long ShownMs { get; set; }
    }

    private sealed class CampaignStats(string name)
    {
        public string Name { get; } = name;
        public int Plays { get; set; }
        public long ShownMs { get; set; }
        public HashSet<string> Screens { get; } = [];
    }

    public void Add(string line)
    {
        lines++;
        if (!Play.TryParse(line, out var play))
        {
            unreadable++;
            return;
        }
        statuses[play.Status] = statuses.GetValueOrDefault(play.Status) + 1;
        playsPerHour[play.Hour]++;
        loadsMs.Add(play.LoadMs);

        // Looking names up by slice makes a string only for those that are new.
        var screenByName = screens.GetAlternateLookup<ReadOnlySpan<char>>();
        if (!screenByName.TryGetValue(play.Screen, out var screen))
        {
            screen = new ScreenStats(play.Screen.ToString());
            screens.Add(screen.Name, screen);
        }
        screen.Plays++;
        screen.ShownMs += play.ShownMs;
        if (play.Status == Status.Failed) screen.Failed++;

        var campaignByName = campaigns.GetAlternateLookup<ReadOnlySpan<char>>();
        if (!campaignByName.TryGetValue(play.Campaign, out var campaign))
        {
            campaign = new CampaignStats(play.Campaign.ToString());
            campaigns.Add(campaign.Name, campaign);
        }
        campaign.Plays++;
        campaign.ShownMs += play.ShownMs;
        campaign.Screens.Add(screen.Name);
    }

    public string Report()
    {
        var report = new StringBuilder();
        var plays = lines - unreadable;
        report.Append(Invariant, $"{lines:N0} lines, {plays:N0} plays, {unreadable:N0} unreadable\n");
        report.Append(Invariant, $"ok {Count(Status.Ok):N0}, failed {Count(Status.Failed):N0}, skipped {Count(Status.Skipped):N0}\n");
        loadsMs.Sort();
        report.Append($"load time in ms: {string.Join(", ", Percentiles.Select(p => $"p{p} {LoadMs(p)}"))}\n");

        report.Append("\nPlays per hour\n");
        var busiest = Math.Max(playsPerHour.Max(), 1);
        foreach (var (hour, count) in playsPerHour.Index())
        {
            report.Append(Invariant, $"  {hour:D2} {count,7:N0} {new string('#', count * 40 / busiest)}\n");
        }

        var byScreen = screens.Values.OrderByDescending(screen => screen.ShownMs).ThenBy(screen => screen.Name, StringComparer.Ordinal).ToList();
        var totalShownMs = byScreen.Sum(screen => screen.ShownMs);
        report.Append(Invariant, $"\nTop screens of {byScreen.Count}\n");
        foreach (var screen in byScreen.Take(10))
        {
            var share = FormatPercent(screen.ShownMs, totalShownMs);
            report.Append(Invariant, $"  {screen.Name,-12} {screen.Plays,7:N0} plays {FormatDuration(screen.ShownMs),10} {share,6}\n");
        }

        var byCampaign = campaigns.Values.OrderByDescending(campaign => campaign.ShownMs).ThenBy(campaign => campaign.Name, StringComparer.Ordinal).ToList();
        report.Append(Invariant, $"\nTop campaigns of {byCampaign.Count}\n");
        foreach (var campaign in byCampaign.Take(10))
        {
            var share = FormatPercent(campaign.ShownMs, totalShownMs);
            report.Append(Invariant, $"  {campaign.Name,-12} {campaign.Plays,7:N0} plays {FormatDuration(campaign.ShownMs),10} {share,6} on {campaign.Screens.Count} screens\n");
        }

        var worst = byScreen.Where(screen => screen.Plays >= 100).ToList();
        worst.Sort((a, b) =>
        {
            var byShare = ((long)b.Failed * a.Plays).CompareTo((long)a.Failed * b.Plays);
            return byShare != 0 ? byShare : string.CompareOrdinal(a.Name, b.Name);
        });
        report.Append("\nLeast reliable screens\n");
        foreach (var screen in worst.Take(10))
        {
            report.Append(Invariant, $"  {screen.Name,-12} {screen.Failed,7:N0} of {screen.Plays:N0} failed, {FormatPercent(screen.Failed, screen.Plays)}\n");
        }
        return report.ToString();
    }

    private int Count(Status status) => statuses.GetValueOrDefault(status);

    /// <summary>By nearest rank, once the list is sorted.</summary>
    private int LoadMs(int percentile)
    {
        var rank = (percentile * loadsMs.Count + 99) / 100;
        return rank == 0 ? 0 : loadsMs[rank - 1];
    }

    private static string FormatDuration(long ms)
    {
        var seconds = ms / 1000;
        return string.Create(Invariant, $"{seconds / 3600}:{seconds / 60 % 60:D2}:{seconds % 60:D2}");
    }

    /// <summary>One decimal, rounded half up.</summary>
    private static string FormatPercent(long part, long whole)
    {
        var tenths = (part * 2000 + whole) / (whole * 2);
        return string.Create(Invariant, $"{tenths / 10}.{tenths % 10}%");
    }
}
