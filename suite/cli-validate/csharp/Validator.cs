using System.Globalization;
using System.Text;
using System.Text.Json;

internal sealed record Campaign(string? Id, int? Days, long? BudgetCents, List<string> Countries, List<string> Creatives, bool IsValid);

internal static class Validator
{
    private const long MaxBudgetCents = 1_000_000_000;

    private static readonly string[] Currencies = ["DKK", "EUR", "GBP", "NOK", "PLN", "SEK"];
    private static readonly string[] Countries = ["BE", "DK", "ES", "FI", "GB", "IE", "NL", "NO", "PL", "SE"];
    private static readonly string[] Venues = ["airport", "bus_shelter", "cinema", "gym", "mall", "metro", "office", "pub", "rail", "retail", "street", "supermarket"];

    private static readonly string[] ConfigProperties = ["version", "currency", "creatives", "campaigns"];
    private static readonly string[] CreativeProperties = ["id", "width", "height", "seconds"];
    private static readonly string[] CampaignProperties = ["id", "advertiser", "start", "end", "budgetCents", "dailyCapCents", "maxCpmCents", "countries", "venues", "hours", "creatives"];
    private static readonly string[] HoursProperties = ["from", "to"];

    /// <summary>Returns the report.</summary>
    public static string Validate(JsonElement config)
    {
        var reader = new Reader();
        var root = reader.Object(config, "config", ConfigProperties);
        reader.Integer(root, "version", "config", 1, 1);
        var currency = reader.Text(root, "currency", "config");
        if (currency is not null && !Currencies.Contains(currency)) reader.Error("config.currency", $"\"{currency}\" is unknown");

        var creativeIds = new HashSet<string>();
        var creatives = reader.List(root, "creatives", "config")
            .Select((value, i) => ReadCreative(reader, value, $"creatives[{i}]", creativeIds)).ToList();
        var campaignIds = new HashSet<string>();
        var campaigns = reader.List(root, "campaigns", "config")
            .Select((value, i) => ReadCampaign(reader, value, $"campaigns[{i}]", campaignIds, creativeIds)).ToList();

        var used = campaigns.SelectMany(campaign => campaign.Creatives).ToHashSet();
        foreach (var (i, id) in creatives.Index())
        {
            if (id is not null && !used.Contains(id)) reader.Warn($"creatives[{i}]", $"\"{id}\" is not used");
        }

        var valid = campaigns.Where(campaign => campaign.IsValid).ToList();
        var report = new StringBuilder($"{creatives.Count} creatives, {campaigns.Count} campaigns\n\n");
        AppendFindings(report, "Errors", reader.Errors);
        AppendFindings(report, "Warnings", reader.Warnings);
        report.Append($"Campaigns\n  {"id",-24} days {"budget",14}  {"status",-10}  countries\n");
        foreach (var campaign in campaigns) AppendCampaign(report, campaign);
        var total = FormatCents(valid.Sum(campaign => campaign.BudgetCents ?? 0));
        report.Append($"\n{valid.Count} of {campaigns.Count} campaigns are ok, with a budget of {total} {currency}\n");
        return report.ToString();
    }

    private static string? ReadCreative(Reader reader, JsonElement value, string path, HashSet<string> taken)
    {
        if (reader.Object(value, path, CreativeProperties) is not { } creative) return null;
        var id = reader.Id(creative, path, taken);
        reader.Integer(creative, "width", path, 1, 7680);
        reader.Integer(creative, "height", path, 1, 7680);
        reader.Integer(creative, "seconds", path, 5, 60);
        return id;
    }

    private static Campaign ReadCampaign(Reader reader, JsonElement value, string path, HashSet<string> taken, HashSet<string> creativeIds)
    {
        var errorsBefore = reader.Errors.Count;
        if (reader.Object(value, path, CampaignProperties) is not { } campaign) return new Campaign(null, null, null, [], [], false);
        var id = reader.Id(campaign, path, taken);
        reader.Text(campaign, "advertiser", path);

        var start = reader.Date(campaign, "start", path);
        var end = reader.Date(campaign, "end", path);
        var days = end?.DayNumber - start?.DayNumber + 1;
        if (days < 1)
        {
            reader.Error($"{path}.end", "is before the start");
            days = null;
        }

        var budgetCents = reader.Integer(campaign, "budgetCents", path, 1, MaxBudgetCents);
        var dailyCapCents = reader.Integer(campaign, "dailyCapCents", path, 1, budgetCents ?? MaxBudgetCents);
        if (dailyCapCents * days is { } spendable && spendable < budgetCents)
        {
            reader.Warn($"{path}.dailyCapCents", $"allows only {FormatCents(spendable)} of {FormatCents(budgetCents.Value)} to be spent");
        }
        reader.Integer(campaign, "maxCpmCents", path, 50, 10_000);

        var countries = reader.Names(campaign, "countries", path, Countries.Contains);
        reader.Names(campaign, "venues", path, Venues.Contains);
        var hoursPath = $"{path}.hours";
        if (reader.Object(Reader.Get(campaign, "hours"), hoursPath, HoursProperties) is { } hours)
        {
            var from = reader.Integer(hours, "from", hoursPath, 0, 23);
            reader.Integer(hours, "to", hoursPath, (from ?? 0) + 1, 24);
        }
        var creatives = reader.Names(campaign, "creatives", path, creativeIds.Contains);
        return new Campaign(id, days, budgetCents, countries, creatives, reader.Errors.Count == errorsBefore);
    }

    private static void AppendFindings(StringBuilder report, string title, List<Finding> findings)
    {
        report.Append($"{title} ({findings.Count})\n");
        foreach (var line in findings.Select(finding => $"  {finding.Path,-32} {finding.Message}\n").Order(StringComparer.Ordinal)) report.Append(line);
        report.Append('\n');
    }

    private static void AppendCampaign(StringBuilder report, Campaign campaign)
    {
        var days = campaign.Days?.ToString(CultureInfo.InvariantCulture) ?? "-";
        var budget = campaign.BudgetCents is { } cents ? FormatCents(cents) : "-";
        var status = campaign.IsValid ? "ok" : "has errors";
        report.Append($"  {campaign.Id ?? "-",-24} {days,4} {budget,14}  {status,-10}  {string.Join(' ', campaign.Countries)}\n");
    }

    private static string FormatCents(long cents) => (cents / 100m).ToString("N2", CultureInfo.InvariantCulture);
}
