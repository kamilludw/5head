using FiveHead;

/// <param name="Most">Most plays in one pass of the loop.</param>
/// <param name="Least">Least plays in one pass of the loop.</param>
internal sealed record Creative(int Advertiser, int Category, int Seconds, int Most, int Least)
{
    /// <summary>A creative may leave this much of its slot unused.</summary>
    private const int SlackSeconds = 5;

    public bool Fits(int slotSeconds) => slotSeconds >= Seconds && slotSeconds <= Seconds + SlackSeconds;
}

internal readonly record struct Pin(int Slot, int Creative);

/// <summary>A loop to fill: the last slot is followed by the first. At most 32 creatives, so that a set of them fits an integer.</summary>
/// <param name="BlockedCategories">Bit c is set if category c may not run on this screen.</param>
/// <param name="Exclusions">Pairs of categories that may not share a loop.</param>
internal sealed record Loop(int[] SlotSeconds, Creative[] Creatives, uint BlockedCategories, (int, int)[] Exclusions, List<Pin> Pins)
{
    private const int Advertisers = 16;

    /// <summary>The categories used here; few, so that they get in each other's way.</summary>
    private const int Categories = 12;
    private static readonly int[] Lengths = [10, 10, 10, 15, 15, 20];

    public static Loop Draw(Rng rng, uint blockedCategories)
    {
        var slotSeconds = new int[20 + rng.Below(9)];
        for (var slot = 0; slot < slotSeconds.Length; slot++) slotSeconds[slot] = DrawSeconds(rng);
        var loopsPerHour = 3600 / slotSeconds.Sum();
        var categories = new int[Advertisers];
        for (var a = 0; a < categories.Length; a++) categories[a] = rng.Below(Categories);
        var creatives = new Creative[24 + rng.Below(9)];
        for (var c = 0; c < creatives.Length; c++)
        {
            var advertiser = rng.Below(Advertisers);
            var seconds = DrawSeconds(rng);
            var most = (10 + rng.Below(30)) / loopsPerHour;
            var guaranteed = Math.Max(rng.Below(8) - 5, 0);
            var category = categories[advertiser];
            // Nobody guarantees plays that a cap or the screen forbids.
            var least = (blockedCategories >> category & 1) == 1 ? 0 : Math.Min(guaranteed, most);
            creatives[c] = new Creative(advertiser, category, seconds, most, least);
        }
        var exclusions = new (int, int)[2];
        for (var n = 0; n < exclusions.Length; n++)
        {
            var category = rng.Below(Categories);
            exclusions[n] = (category, (category + 1 + rng.Below(Categories - 1)) % Categories);
        }
        List<Pin> pins = [];
        for (var left = rng.Below(4); left > 0; left--)
        {
            var creative = rng.Below(creatives.Length);
            var slot = rng.Below(slotSeconds.Length);
            if (creatives[creative].Fits(slotSeconds[slot]) && !pins.Exists(pin => pin.Slot == slot)) pins.Add(new Pin(slot, creative));
        }
        return new Loop(slotSeconds, creatives, blockedCategories, exclusions, pins);
    }

    private static int DrawSeconds(Rng rng) => Lengths[rng.Below(Lengths.Length)];

    public bool MayRun(Creative creative) => creative.Most > 0 && (BlockedCategories >> creative.Category & 1) == 0;

    public bool Excludes(Creative a, Creative b) =>
        Exclusions.Contains((a.Category, b.Category)) || Exclusions.Contains((b.Category, a.Category));
}
