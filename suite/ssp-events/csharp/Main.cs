using FiveHead;

const int NoticesPerIteration = 200_000;

var stream = Sender.MakeStream();

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var first = rng.Below(stream.Length - NoticesPerIteration);
    var pipeline = new Pipeline(30_000 + rng.Below(90_000));
    foreach (var notice in stream.AsSpan(first, NoticesPerIteration)) pipeline.Process(notice);
    return pipeline.Finish();
});

/// <summary>Times are in milliseconds.</summary>
internal sealed record Notice(string Id, string Bid, int Campaign, int At, int ArrivedAt, Detail Detail);

internal abstract record Detail;

internal sealed record Win(int PriceCents) : Detail;

internal sealed record Loss(int Reason) : Detail;

internal sealed record Play(int Seconds) : Detail;

/// <summary>One campaign in one minute.</summary>
internal sealed class Sums
{
    public int Wins { get; set; }
    public int SpendCents { get; set; }
    /// <summary>By reason.</summary>
    public int[] Losses { get; } = new int[4];
    public int Plays { get; set; }
    public int Seconds { get; set; }
    public int Pairs { get; set; }
    public int PairedCents { get; set; }
    /// <summary>From win to play, summed over the pairs.</summary>
    public long DelayMs { get; set; }
}

internal sealed class Pipeline(int lateness)
{
    public const int Campaigns = 40;
    private const int Minute = 60_000;
    private const int DedupeMs = 10 * Minute;
    private const int JoinMs = 15 * Minute;

    private readonly Hash hash = new();

    private readonly HashSet<string> known = [];
    private readonly Queue<Notice> knownByArrival = [];
    /// <summary>By bid: the half of a pair that came first.</summary>
    private readonly Dictionary<string, Notice> waiting = [];
    private readonly Queue<Notice> waitingByArrival = [];

    private readonly Dictionary<int, Dictionary<int, Sums>> windows = [];
    /// <summary>The minutes before this one are closed.</summary>
    private int firstOpen;

    private int duplicates;
    private int late;
    private readonly int[] unplayed = new int[Campaigns];
    private readonly int[] orphaned = new int[Campaigns];

    public void Process(Notice notice)
    {
        ForgetIds(notice.ArrivedAt - DedupeMs);
        GiveUp(notice.ArrivedAt - JoinMs);
        if (!known.Add(notice.Id))
        {
            duplicates++;
            return;
        }
        knownByArrival.Enqueue(notice);

        var minute = notice.At / Minute;
        if (minute < firstOpen)
        {
            late++;
            return;
        }
        Count(notice, minute);
        CloseBefore((notice.At - lateness) / Minute);
    }

    public uint Finish()
    {
        CloseBefore(int.MaxValue);
        hash.AddInt(duplicates);
        hash.AddInt(late);
        hash.AddInt(known.Count);
        hash.AddInt(waiting.Count);
        for (var campaign = 0; campaign < Campaigns; campaign++)
        {
            hash.AddInt(unplayed[campaign]);
            hash.AddInt(orphaned[campaign]);
        }
        return hash.Value;
    }

    private void ForgetIds(int until)
    {
        while (knownByArrival.TryPeek(out var first) && first.ArrivedAt <= until) known.Remove(knownByArrival.Dequeue().Id);
    }

    private void GiveUp(int until)
    {
        while (waitingByArrival.TryPeek(out var first) && first.ArrivedAt <= until)
        {
            waitingByArrival.Dequeue();
            // It may have found its other half since.
            if (!waiting.TryGetValue(first.Bid, out var held) || !ReferenceEquals(held, first)) continue;
            waiting.Remove(first.Bid);
            var abandoned = first.Detail is Win ? unplayed : orphaned;
            abandoned[first.Campaign]++;
        }
    }

    private void Count(Notice notice, int minute)
    {
        if (!windows.TryGetValue(minute, out var window)) windows[minute] = window = [];
        if (!window.TryGetValue(notice.Campaign, out var sums)) window[notice.Campaign] = sums = new Sums();
        switch (notice.Detail)
        {
            case Win win:
                sums.Wins++;
                sums.SpendCents += win.PriceCents;
                break;
            case Loss loss:
                sums.Losses[loss.Reason]++;
                return;
            case Play play:
                sums.Plays++;
                sums.Seconds += play.Seconds;
                break;
        }
        if (!waiting.TryGetValue(notice.Bid, out var other) || PairUp(notice, other) is not var (priceCents, delayMs))
        {
            waiting[notice.Bid] = notice;
            waitingByArrival.Enqueue(notice);
            return;
        }
        waiting.Remove(notice.Bid);
        sums.Pairs++;
        sums.PairedCents += priceCents;
        sums.DelayMs += delayMs;
    }

    /// <summary>Null unless one is a win and the other a play.</summary>
    private static (int PriceCents, int DelayMs)? PairUp(Notice a, Notice b) => (a.Detail, b.Detail) switch
    {
        (Win win, Play) => (win.PriceCents, b.At - a.At),
        (Play, Win win) => (win.PriceCents, a.At - b.At),
        _ => null,
    };

    private void CloseBefore(int minute)
    {
        if (minute <= firstOpen) return;
        firstOpen = minute;
        foreach (var due in windows.Keys.Where(m => m < minute).Order().ToArray())
        {
            HashWindow(due, windows[due]);
            windows.Remove(due);
        }
    }

    private void HashWindow(int minute, Dictionary<int, Sums> window)
    {
        hash.AddInt(minute);
        hash.AddInt(window.Count);
        foreach (var (campaign, sums) in window.OrderBy(entry => entry.Key))
        {
            hash.AddInt(campaign);
            hash.AddInt(sums.Wins);
            hash.AddInt(sums.SpendCents);
            foreach (var count in sums.Losses) hash.AddInt(count);
            hash.AddInt(sums.Plays);
            hash.AddInt(sums.Seconds);
            hash.AddInt(sums.Pairs);
            hash.AddInt(sums.PairedCents);
            hash.AddInt(sums.DelayMs);
        }
    }
}

/// <summary>Draws the bids and the notices that follow from them.</summary>
internal sealed class Sender
{
    private static readonly int[] Seconds = [10, 15, 20, 30];

    private readonly Rng rng = new(63);
    private readonly List<Notice> sent = [];

    public static Notice[] MakeStream()
    {
        var sender = new Sender();
        var at = 0;
        for (var b = 0u; b < 240_000; b++)
        {
            at += sender.rng.Below(60);
            var u = sender.rng.Float();
            sender.SendBid($"{b * 0x9e3779b1:x8}", (int)(u * u * Pipeline.Campaigns), at);
        }
        // OrderBy is stable, so notices that arrive together keep their order.
        return [.. sender.sent.OrderBy(notice => notice.ArrivedAt)];
    }

    private void SendBid(string bid, int campaign, int at)
    {
        bool plays;
        if (rng.Below(100) < 35)
        {
            Send("win", bid, campaign, at, new Win(100 + rng.Below(900)));
            plays = rng.Below(10) != 0;
        }
        else
        {
            Send("loss", bid, campaign, at, new Loss(rng.Below(4)));
            plays = rng.Below(200) == 0;
        }
        if (!plays) return;
        var playedAt = at + 1000 + rng.Below(240_000);
        Send("play", bid, campaign, playedAt, new Play(Seconds[rng.Below(4)]));
    }

    private void Send(string kind, string bid, int campaign, int at, Detail detail)
    {
        var notice = new Notice($"{bid}-{kind}", bid, campaign, at, at + DrawDelay(), detail);
        sent.Add(notice);
        if (rng.Below(20) != 0) return;
        var longest = rng.Below(10) == 0 ? 1_200_000 : 60_000;
        sent.Add(notice with { ArrivedAt = notice.ArrivedAt + rng.Below(longest) });
    }

    private int DrawDelay() => rng.Below(rng.Below(100) switch
    {
        < 80 => 2000,
        < 97 => 60_000,
        _ => 900_000,
    });
}
