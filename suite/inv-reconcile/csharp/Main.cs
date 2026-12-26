using FiveHead;

var simulation = new Simulation();
foreach (var screen in Pool.Make(250, 12)) simulation.Play(screen);
var bookings = simulation.Bookings.OrderBy(booking => booking.At).ThenBy(booking => booking.Id).ToArray();
var proofs = simulation.Proofs.OrderBy(proof => proof.ReceivedAt).ThenBy(proof => proof.Id).ToArray();

Bench.Run(args, i =>
{
    var asOf = 36_000 + new Rng((uint)i).Below(57_600);
    var days = Day.ByScreen(bookings.TakeWhile(booking => booking.At <= asOf), proofs.TakeWhile(proof => proof.ReceivedAt <= asOf));
    var campaigns = new Dictionary<int, CampaignReport>();
    var hash = new Hash();
    foreach (var (code, day) in days.OrderBy(entry => entry.Key, StringComparer.Ordinal))
    {
        hash.AddString(code);
        ScreenReport.Reconcile(day, campaigns).AddTo(hash);
    }
    foreach (var (id, campaign) in campaigns.OrderBy(entry => entry.Key))
    {
        hash.AddInt(id);
        hash.AddInt(campaign.Matched);
        hash.AddInt(campaign.Late);
        hash.AddInt(campaign.Missing);
        hash.AddInt(campaign.BookedCents);
        hash.AddInt(campaign.BilledCents);
    }
    return hash.Value;
});

internal sealed record Booking(int Id, string Screen, int Creative, int At, int PriceCents)
{
    private const int CreativesPerCampaign = 10;

    public int Campaign => Creative / CreativesPerCampaign;
}

internal sealed record Proof(int Id, string Screen, int Creative, int At, int ReceivedAt);

/// <summary>What was booked on one screen, and what it says it played.</summary>
internal sealed class Day
{
    public List<Booking> Bookings { get; } = [];
    public List<Proof> Proofs { get; } = [];

    public static Dictionary<string, Day> ByScreen(IEnumerable<Booking> bookings, IEnumerable<Proof> proofs)
    {
        var days = new Dictionary<string, Day>();
        foreach (var booking in bookings) DayOf(booking.Screen).Bookings.Add(booking);
        foreach (var proof in proofs) DayOf(proof.Screen).Proofs.Add(proof);
        foreach (var day in days.Values) day.Proofs.Sort((a, b) => a.At != b.At ? a.At.CompareTo(b.At) : a.Id.CompareTo(b.Id));
        return days;

        Day DayOf(string screen)
        {
            if (!days.TryGetValue(screen, out var day)) days[screen] = day = new Day();
            return day;
        }
    }
}

/// <summary>The proof each booking claims, and which proofs are taken.</summary>
internal sealed class Claims(Day day)
{
    /// <summary>How far a play may be from its booking, in seconds.</summary>
    public const int Tolerance = 90;
    public const int Latest = 1800;

    private readonly bool[] taken = new bool[day.Proofs.Count];

    public Proof?[] Proofs { get; } = new Proof?[day.Bookings.Count];

    public IEnumerable<Proof> Free => day.Proofs.Where((_, n) => !taken[n]);

    /// <summary>Every booking still without a proof takes the first free one played <paramref name="least"/> to <paramref name="most"/> seconds after its time.</summary>
    public void Claim(int least, int most)
    {
        var from = 0;
        for (var b = 0; b < Proofs.Length; b++)
        {
            var booking = day.Bookings[b];
            while (from < taken.Length && day.Proofs[from].At < booking.At + least) from++;
            if (Proofs[b] is not null) continue;
            for (var p = from; p < taken.Length && day.Proofs[p].At <= booking.At + most; p++)
            {
                if (taken[p] || day.Proofs[p].Creative != booking.Creative) continue;
                taken[p] = true;
                Proofs[b] = day.Proofs[p];
                break;
            }
        }
    }
}

internal sealed class CampaignReport
{
    public int Matched { get; set; }
    public int Late { get; set; }
    public int Missing { get; set; }
    public int BookedCents { get; set; }
    public int BilledCents { get; set; }
}

internal sealed class ScreenReport
{
    private readonly List<Booking> missing = [];
    private List<Proof> extra = [];
    private int matched;
    private int late;
    private int billedCents;
    /// <summary>Sum over the matched plays.</summary>
    private int drift;

    public static ScreenReport Reconcile(Day day, Dictionary<int, CampaignReport> campaigns)
    {
        var claims = new Claims(day);
        claims.Claim(-Claims.Tolerance, Claims.Tolerance);
        claims.Claim(Claims.Tolerance + 1, Claims.Latest);

        var report = new ScreenReport { extra = [.. claims.Free] };
        foreach (var (booking, proof) in day.Bookings.Zip(claims.Proofs))
        {
            if (!campaigns.TryGetValue(booking.Campaign, out var campaign)) campaigns[booking.Campaign] = campaign = new CampaignReport();
            campaign.BookedCents += booking.PriceCents;
            report.Add(booking, proof, campaign);
        }
        return report;
    }

    private void Add(Booking booking, Proof? proof, CampaignReport campaign)
    {
        if (proof is null)
        {
            campaign.Missing++;
            missing.Add(booking);
            return;
        }
        var delay = proof.At - booking.At;
        var billed = booking.PriceCents;
        if (delay > Claims.Tolerance)
        {
            billed /= 2;
            campaign.Late++;
            late++;
        }
        else
        {
            campaign.Matched++;
            matched++;
            drift += delay;
        }
        campaign.BilledCents += billed;
        billedCents += billed;
    }

    public void AddTo(Hash hash)
    {
        hash.AddInt(matched);
        hash.AddInt(late);
        hash.AddInt(missing.Count);
        hash.AddInt(extra.Count);
        hash.AddInt(billedCents);
        hash.AddFloat(matched == 0 ? 0 : (double)drift / matched);
        foreach (var booking in missing) hash.AddInt(booking.Id);
        foreach (var proof in extra) hash.AddInt(proof.Id);
    }
}

/// <summary>Draws the bookings of a day and the proofs that the players send.</summary>
internal sealed class Simulation
{
    private static readonly int[] Seconds = [10, 15, 20, 30];

    private readonly Rng rng = new(77);

    public List<Booking> Bookings { get; } = [];
    public List<Proof> Proofs { get; } = [];

    private sealed record Player(string Screen, int ClockError, bool SendsBatches, int[] Rotation);

    public void Play(Screen screen)
    {
        var player = new Player(
            screen.Code, rng.Below(10) == 0 ? rng.Below(121) - 60 : 0, rng.Below(20) == 0, [.. Enumerable.Range(0, 12).Select(_ => rng.Below(2000))]);
        var at = screen.OpenHour * 3600 + rng.Below(30);
        while (at < screen.CloseHour * 3600)
        {
            var creative = Pick(player);
            var seconds = Seconds[rng.Below(4)];
            Bookings.Add(new Booking(Bookings.Count + 1, screen.Code, creative, at, 20 + rng.Below(180)));
            if (DrawPlay(at) is { } playedAt)
            {
                Prove(player, creative, playedAt);
                if (rng.Below(100) == 0) Prove(player, creative, playedAt);
            }
            if (rng.Below(60) == 0) Prove(player, Pick(player), at + rng.Below(60));
            at += seconds + rng.Below(60);
        }
    }

    private int Pick(Player player) => player.Rotation[rng.Below(player.Rotation.Length)];

    /// <summary>When a booking really plays, if it does.</summary>
    private int? DrawPlay(int at) => rng.Below(100) switch
    {
        < 4 => null,
        < 9 => at + 91 + rng.Below(2700),
        _ => at + rng.Below(61) - 20,
    };

    private void Prove(Player player, int creative, int playedAt)
    {
        var receivedAt = playedAt + rng.Below(player.SendsBatches ? 14_400 : 120);
        Proofs.Add(new Proof(Proofs.Count + 1, player.Screen, creative, playedAt + player.ClockError, receivedAt));
    }
}
