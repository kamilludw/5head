using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using FiveHead;

const int LogLines = 40_000;
const int Lines = 13_000;

var setupRng = new Rng(1);
var builder = new StringBuilder();
var starts = new List<int> { 0 };
for (var n = 0; n < LogLines; n++)
{
    builder.Append(Log.MakeLine(setupRng));
    starts.Add(builder.Length);
}
var log = builder.ToString();

Bench.Run(args, i =>
{
    var first = new Rng((uint)i).Below(LogLines - Lines + 1);
    var text = log[starts[first]..starts[first + Lines]];
    var hash = new Hash();
    ScanDates(hash, text);
    ScanUrls(hash, text);
    ScanEmails(hash, text);
    ScanPrices(hash, text);
    ScanIps(hash, text);
    ScanTags(hash, text);
    var masked = Encoding.UTF8.GetBytes(Patterns.Email.Replace(text, "***@$2"));
    if (i % 8 == 7) hash.AddBytes(masked);
    else hash.AddInt(masked.Length);
    return hash.Value;
});

static int ToInt(Group digits) => int.Parse(digits.ValueSpan, CultureInfo.InvariantCulture);

static void CountOne(Dictionary<string, int> counts, string key) => counts[key] = counts.GetValueOrDefault(key) + 1;

static void HashCounts(Hash hash, Dictionary<string, int> counts)
{
    foreach (var (key, count) in counts.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(key);
        hash.AddInt(count);
    }
}

static void ScanDates(Hash hash, string text)
{
    var months = new int[12];
    var seconds = 0;
    foreach (Match match in Patterns.Date.Matches(text))
    {
        months[ToInt(match.Groups[2]) - 1]++;
        seconds += ToInt(match.Groups[4]) * 3600 + ToInt(match.Groups[5]) * 60 + ToInt(match.Groups[6]);
    }
    foreach (var count in months) hash.AddInt(count);
    hash.AddInt(seconds);
}

static void ScanUrls(Hash hash, string text)
{
    var hosts = new Dictionary<string, HostUse>();
    var secure = 0;
    foreach (Match match in Patterns.Url.Matches(text))
    {
        if (match.Groups[1].ValueSpan is "https") secure++;
        var host = match.Groups[2].Value;
        if (!hosts.TryGetValue(host, out var use)) hosts[host] = use = new HostUse();
        use.Matches++;
        use.Parameters += match.Groups[4].Value.Split('&').Length;
        use.PathBytes += match.Groups[3].Length;
    }
    foreach (var (host, use) in hosts.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(host);
        hash.AddInt(use.Matches);
        hash.AddInt(use.Parameters);
        hash.AddInt(use.PathBytes);
    }
    hash.AddInt(secure);
}

static void ScanEmails(Hash hash, string text)
{
    var domains = new Dictionary<string, int>();
    var nameBytes = 0;
    foreach (Match match in Patterns.Email.Matches(text))
    {
        CountOne(domains, match.Groups[2].Value);
        nameBytes += match.Groups[1].Length;
    }
    HashCounts(hash, domains);
    hash.AddInt(nameBytes);
}

static void ScanPrices(Hash hash, string text)
{
    var currencies = new Dictionary<string, Spend>();
    foreach (Match match in Patterns.Price.Matches(text))
    {
        var currency = match.Groups[1].Value;
        if (!currencies.TryGetValue(currency, out var spend)) currencies[currency] = spend = new Spend();
        spend.Matches++;
        spend.Cents += ToInt(match.Groups[2]) * 100 + ToInt(match.Groups[3]);
    }
    foreach (var (currency, spend) in currencies.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(currency);
        hash.AddInt(spend.Matches);
        hash.AddInt(spend.Cents);
    }
}

static void ScanIps(Hash hash, string text)
{
    var bad = 0;
    foreach (Match match in Patterns.Ip.Matches(text))
    {
        var address = 0u;
        var isGood = true;
        for (var group = 1; group <= 4; group++)
        {
            var n = ToInt(match.Groups[group]);
            isGood &= n < 256;
            address = (address << 8) + (uint)n;
        }
        if (isGood) hash.Add(address);
        else bad++;
    }
    hash.AddInt(bad);
}

static void ScanTags(Hash hash, string text)
{
    var tags = new Dictionary<string, int>();
    foreach (Match match in Patterns.Tag.Matches(text)) CountOne(tags, match.Groups[1].Value);
    HashCounts(hash, tags);
}

internal sealed class HostUse
{
    public int Matches { get; set; }
    public int Parameters { get; set; }
    public int PathBytes { get; set; }
}

internal sealed class Spend
{
    public int Matches { get; set; }
    public int Cents { get; set; }
}

internal static partial class Patterns
{
    [GeneratedRegex(@"([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z")]
    public static partial Regex Date { get; }

    [GeneratedRegex(@"(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)")]
    public static partial Regex Url { get; }

    [GeneratedRegex(@"([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)")]
    public static partial Regex Email { get; }

    [GeneratedRegex(@"(EUR|GBP|SEK) ([0-9]+)\.([0-9]{2})")]
    public static partial Regex Price { get; }

    [GeneratedRegex(@"\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b")]
    public static partial Regex Ip { get; }

    [GeneratedRegex(@"#([a-z][a-z0-9_]*)")]
    public static partial Regex Tag { get; }
}
