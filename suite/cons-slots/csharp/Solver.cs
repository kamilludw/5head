internal enum Outcome
{
    Solved,
    Infeasible,
    GaveUp,
}

/// <summary>
/// Backtracking with forward checking: every open slot keeps the set of creatives that may still go there.
/// Sets of creatives are bits of an integer.
/// </summary>
internal sealed class Solver
{
    private const int NodeLimit = 2_000;

    private readonly Creative[] creatives;
    private readonly List<Pin> pins;
    private readonly uint[] domains;
    private readonly int[] plays;

    /// <summary>Slots and their domains as they were before each change, to undo it.</summary>
    private readonly Stack<(int Slot, uint Domain)> trail = new();

    // For each creative, the creatives it keeps out of the next slot, of the next two, and of the whole loop.
    private readonly uint[] sameCategory;
    private readonly uint[] sameAdvertiser;
    private readonly uint[] excluded;

    public int Nodes { get; private set; }

    /// <summary>Creative in each slot.</summary>
    public int?[] Placed { get; }

    public Solver(Loop loop)
    {
        creatives = loop.Creatives;
        pins = loop.Pins;
        domains = Array.ConvertAll(loop.SlotSeconds, seconds => SetOf(c => c.Fits(seconds) && loop.MayRun(c)));
        plays = new int[creatives.Length];
        sameCategory = Array.ConvertAll(creatives, a => SetOf(b => a.Category == b.Category));
        sameAdvertiser = Array.ConvertAll(creatives, a => SetOf(b => a.Advertiser == b.Advertiser));
        excluded = Array.ConvertAll(creatives, a => SetOf(b => loop.Excludes(a, b)));
        Placed = new int?[loop.SlotSeconds.Length];
    }

    private uint SetOf(Predicate<Creative> test)
    {
        var set = 0u;
        for (var c = 0; c < creatives.Length; c++)
        {
            if (test(creatives[c])) set |= 1u << c;
        }
        return set;
    }

    public Outcome Solve()
    {
        foreach (var (slot, creative) in pins)
        {
            if ((domains[slot] >> creative & 1) == 0 || !Place(slot, creative)) return Outcome.Infeasible;
        }
        return MeetsMinimums() ? Search() : Outcome.Infeasible;
    }

    private Outcome Search()
    {
        if (TightestSlot() is not { } slot) return Outcome.Solved;
        var domain = domains[slot];
        var owed = OwedCreatives();
        foreach (var choices in (ReadOnlySpan<uint>)[domain & owed, domain & ~owed])
        {
            for (var rest = choices; rest != 0; rest &= rest - 1)
            {
                if (Nodes == NodeLimit) return Outcome.GaveUp;
                Nodes++;
                var mark = trail.Count;
                var creative = (int)uint.TrailingZeroCount(rest);
                if (Place(slot, creative) && MeetsMinimums())
                {
                    var outcome = Search();
                    if (outcome != Outcome.Infeasible) return outcome;
                }
                Undo(slot, creative, mark);
            }
        }
        return Outcome.Infeasible;
    }

    /// <summary>The open slot with the fewest candidates; the first of equals.</summary>
    private int? TightestSlot()
    {
        int? tightest = null;
        var fewest = uint.MaxValue;
        for (var slot = 0; slot < domains.Length; slot++)
        {
            if (Placed[slot] is not null) continue;
            var candidates = uint.PopCount(domains[slot]);
            if (candidates >= fewest) continue;
            tightest = slot;
            fewest = candidates;
        }
        return tightest;
    }

    private uint OwedCreatives()
    {
        var owed = 0u;
        for (var c = 0; c < creatives.Length; c++)
        {
            if (plays[c] < creatives[c].Least) owed |= 1u << c;
        }
        return owed;
    }

    /// <summary>Fills a slot and narrows the open ones; false if one of them has no candidate left.</summary>
    private bool Place(int slot, int creative)
    {
        Placed[slot] = creative;
        plays[creative]++;
        var usedUp = plays[creative] == creatives[creative].Most ? 1u << creative : 0;
        for (var other = 0; other < domains.Length; other++)
        {
            if (Placed[other] is not null) continue;
            var apart = Math.Abs(slot - other);
            var distance = Math.Min(apart, domains.Length - apart);
            var barred = usedUp | excluded[creative];
            if (distance == 1) barred |= sameCategory[creative];
            if (distance <= 2) barred |= sameAdvertiser[creative];
            var domain = domains[other];
            if ((domain & barred) == 0) continue;
            trail.Push((other, domain));
            domains[other] = domain & ~barred;
            if (domains[other] == 0) return false;
        }
        return true;
    }

    private void Undo(int slot, int creative, int mark)
    {
        while (trail.Count > mark)
        {
            var (other, domain) = trail.Pop();
            domains[other] = domain;
        }
        plays[creative]--;
        Placed[slot] = null;
    }

    /// <summary>Whether the open slots still have room for every play that is owed.</summary>
    private bool MeetsMinimums()
    {
        var open = Placed.Count(creative => creative is null);
        var totalOwed = 0;
        for (var c = 0; c < creatives.Length; c++)
        {
            var owed = creatives[c].Least - plays[c];
            if (owed <= 0) continue;
            totalOwed += owed;
            var candidates = 0;
            for (var slot = 0; slot < domains.Length; slot++)
            {
                if (Placed[slot] is null && (domains[slot] >> c & 1) == 1) candidates++;
            }
            if (candidates < owed) return false;
        }
        return totalOwed <= open;
    }
}
