using FiveHead;

var pool = Pool.Make(3_000, 2);
var campaignRng = new Rng(11);
var campaigns = Enumerable.Range(1, 400).Select(id => Campaign.Draw(campaignRng, id)).ToArray();

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    var day = 14 + rng.Below(14);
    var soldHundredths = new int[campaigns.Length + 1];
    var playedSlots = new int[campaigns.Length + 1];
    for (var n = 0; n < 150; n++)
    {
        var screen = pool[rng.Below(pool.Length)];
        var bookings = Booking.Book(campaigns, screen, day);
        foreach (var (slot, campaign, creative) in Playlist.Build(screen, bookings))
        {
            hash.AddInt(slot);
            hash.AddInt(campaign);
            hash.AddInt(creative);
        }
        foreach (var booking in bookings)
        {
            var campaign = booking.Campaign;
            soldHundredths[campaign.Id] += campaign.Share * campaign.CountOpenHours(screen) * Playlist.SlotsPerHour;
            playedSlots[campaign.Id] += booking.Plays * campaign.SpotSlots;
        }
    }
    foreach (var campaign in campaigns)
    {
        hash.AddInt(soldHundredths[campaign.Id]);
        hash.AddInt(playedSlots[campaign.Id]);
    }
    return hash.Value;
});

/// <param name="Weekdays">Bit 0 is Monday.</param>
/// <param name="Hours">Bit h is the hour from h:00.</param>
/// <param name="Share">Percent of the screen's time in those hours.</param>
/// <param name="Gap">Slots between two of its plays.</param>
internal sealed record Campaign(
    int Id, int Category, string[] Countries, string AvoidedVenue, int FirstDay, int FlightDays, int Weekdays, int Hours,
    int Share, int SpotSlots, int Gap, int Creatives)
{
    private const int AllWeek = 0b111_1111;
    private const int WorkingDays = 0b001_1111;
    private const int Weekend = 0b110_0000;
    private static readonly int[] WeekPatterns = [AllWeek, AllWeek, WorkingDays, Weekend];
    private static readonly int[] Dayparts = [HoursFrom(0, 24), HoursFrom(6, 10), HoursFrom(11, 14), HoursFrom(16, 20), HoursFrom(7, 10) | HoursFrom(16, 19), HoursFrom(20, 24)];

    // Arguments are evaluated from left to right, which is the order of the draws.
    public static Campaign Draw(Rng rng, int id) => new(
        id, rng.Below(Pool.CategoryCount), [Pool.Countries[rng.Below(12)], Pool.Countries[rng.Below(12)], Pool.Countries[rng.Below(12)]], Pool.Venues[rng.Below(16)],
        rng.Below(28), 7 + rng.Below(28), WeekPatterns[rng.Below(4)], Dayparts[rng.Below(6)],
        4 + rng.Below(14), 1 + rng.Below(3), 2 + rng.Below(8), 1 + rng.Below(4));

    /// <summary>Bits for the hours from <paramref name="from"/> until <paramref name="to"/>.</summary>
    public static int HoursFrom(int from, int to) => ((1 << (to - from)) - 1) << from;

    public bool MayRun(Screen screen, int day) =>
        Countries.Contains(screen.Country) && AvoidedVenue != screen.Venue
        && (screen.BlockedCategories >> Category & 1) == 0
        && day >= FirstDay && day < FirstDay + FlightDays
        && (Weekdays >> (day % 7) & 1) == 1;

    public bool IsActive(int hour) => (Hours >> hour & 1) == 1;

    public int CountOpenHours(Screen screen) => int.PopCount(Hours & HoursFrom(screen.OpenHour, screen.CloseHour));
}

/// <summary>A campaign on one screen for one day.</summary>
internal sealed class Booking(Campaign campaign)
{
    /// <summary>Percent of an hour that may be sold; the rest is for house content.</summary>
    private const int MaxSold = 95;

    public Campaign Campaign => campaign;
    public int Credit { get; set; }
    /// <summary>First slot at which it may play again.</summary>
    public int ReadyAt { get; set; }
    public int Plays { get; set; }

    public static List<Booking> Book(Campaign[] campaigns, Screen screen, int day)
    {
        var sold = new int[24];
        var bookings = new List<Booking>();
        foreach (var campaign in campaigns)
        {
            var active = campaign.Hours & Campaign.HoursFrom(screen.OpenHour, screen.CloseHour);
            if (active == 0 || !campaign.MayRun(screen, day) || IsSoldOut(sold, active, campaign.Share)) continue;
            for (var hour = 0; hour < sold.Length; hour++)
            {
                if ((active >> hour & 1) == 1) sold[hour] += campaign.Share;
            }
            bookings.Add(new Booking(campaign));
        }
        return bookings;
    }

    private static bool IsSoldOut(int[] sold, int active, int share)
    {
        for (var hour = 0; hour < sold.Length; hour++)
        {
            if ((active >> hour & 1) == 1 && sold[hour] + share > MaxSold) return true;
        }
        return false;
    }
}

internal readonly record struct Play(int Slot, int Campaign, int Creative);

internal static class Playlist
{
    public const int SlotsPerHour = 360;
    /// <summary>Limits what a campaign held back by separation rules can catch up on.</summary>
    private const int MaxCredit = 300;
    /// <summary>Slots between two plays of one category.</summary>
    private const int CategoryGap = 4;
    private const int House = 0;
    private const int HouseCreatives = 8;

    public static List<Play> Build(Screen screen, List<Booking> bookings)
    {
        var playlist = new List<Play>();
        var categoryReadyAt = new int[Pool.CategoryCount];
        var housePlays = 0;
        for (var hour = screen.OpenHour; hour < screen.CloseHour; hour++)
        {
            var active = bookings.Where(booking => booking.Campaign.IsActive(hour)).ToArray();
            var end = (hour + 1) * SlotsPerHour;
            var slot = hour * SlotsPerHour;
            while (slot < end)
            {
                var due = NextDue(active, slot, end, categoryReadyAt);
                var length = due?.Campaign.SpotSlots ?? 1;
                foreach (var booking in active) booking.Credit = Math.Min(booking.Credit + booking.Campaign.Share * length, MaxCredit);
                if (due is null)
                {
                    playlist.Add(new Play(slot, House, housePlays % HouseCreatives));
                    housePlays++;
                }
                else
                {
                    var campaign = due.Campaign;
                    playlist.Add(new Play(slot, campaign.Id, due.Plays % campaign.Creatives));
                    due.Plays++;
                    due.Credit -= 100 * length;
                    due.ReadyAt = slot + length + campaign.Gap;
                    categoryReadyAt[campaign.Category] = slot + length + CategoryGap;
                }
                slot += length;
            }
        }
        return playlist;
    }

    /// <summary>The booking with the highest credit that may play now, if any.</summary>
    private static Booking? NextDue(Booking[] active, int slot, int end, int[] categoryReadyAt)
    {
        Booking? best = null;
        foreach (var booking in active)
        {
            if (booking.Credit < 0 || (best is not null && booking.Credit <= best.Credit)) continue;
            var campaign = booking.Campaign;
            if (slot + campaign.SpotSlots > end || slot < booking.ReadyAt || slot < categoryReadyAt[campaign.Category]) continue;
            best = booking;
        }
        return best;
    }
}
