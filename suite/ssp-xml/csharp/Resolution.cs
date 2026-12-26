using System.Globalization;
using FiveHead;

internal enum Outcome
{
    Ok,
    Missing,
    Malformed,
    Empty,
    Refused,
    TooDeep,
    NoMedia,
}

internal sealed record Play(string System, Inline Inline, Linear Linear, Media Media);

/// <summary>What the documents of a chain add up to.</summary>
internal sealed class Resolution
{
    private const int MaxWrappers = 5;

    private readonly Outcome outcome;
    private readonly List<string> impressions = [];
    private readonly List<Tracking> trackings = [];
    private readonly List<string> errors = [];
    private int documents;

    /// <summary>Only if the outcome is <see cref="Outcome.Ok"/>.</summary>
    private Play? play;

    /// <summary>Only if the outcome is <see cref="Outcome.Malformed"/>.</summary>
    private readonly Fault? fault;

    public Resolution(Dictionary<string, string> server, Request request)
    {
        try
        {
            outcome = Follow(server, request);
        }
        catch (XmlFaultException e)
        {
            outcome = Outcome.Malformed;
            fault = e.Fault;
        }
    }

    private Outcome Follow(Dictionary<string, string> server, Request request)
    {
        var url = request.Url;
        var mayFollow = true;
        while (documents <= MaxWrappers)
        {
            if (!server.TryGetValue(url, out var xml)) return Outcome.Missing;
            documents++;
            if (new AdReader(xml).ReadDocument() is not { } ad) return Outcome.Empty;
            impressions.AddRange(ad.Impressions);
            trackings.AddRange(ad.Linear.Trackings);
            errors.AddRange(ad.Errors);
            switch (ad.Body)
            {
                case Inline inline:
                    if (PickMedia(ad.Linear.Media, request) is not { } media) return Outcome.NoMedia;
                    play = new Play(ad.System, inline, ad.Linear, media);
                    return Outcome.Ok;
                case Wrapper wrapper:
                    if (!mayFollow) return Outcome.Refused;
                    (url, mayFollow) = wrapper;
                    break;
            }
        }
        return Outcome.TooDeep;
    }

    /// <summary>The playable file nearest to the screen in size, then the one with the highest bit rate, then the first.</summary>
    private static Media? PickMedia(List<Media> files, Request request)
    {
        var screen = request.Screen;
        return files
            .Where(file => file.Kind == "video/mp4" && !file.Streaming && file.Bitrate <= request.MaxBitrate)
            .Where(file => (file.Height > file.Width) == (screen.Height > screen.Width))
            .MinBy(file => (Math.Abs(file.Width - screen.Width) + Math.Abs(file.Height - screen.Height), -file.Bitrate));
    }

    private int ErrorCode => outcome switch
    {
        Outcome.Missing => 301,
        Outcome.Malformed => 100,
        Outcome.Empty => 303,
        Outcome.Refused or Outcome.TooDeep => 302,
        Outcome.NoMedia => 403,
        _ => throw new InvalidOperationException("The chain did not fail."),
    };

    public void AddTo(Hash hash)
    {
        hash.AddInt((int)outcome);
        hash.AddInt(documents);
        hash.AddInt(fault is { } known ? (int)known + 1 : 0);
        hash.AddInt(impressions.Count);
        foreach (var url in impressions) hash.AddString(url);
        hash.AddInt(trackings.Count);
        foreach (var (name, url) in trackings)
        {
            hash.AddString(name);
            hash.AddString(url);
        }
        if (play is null)
        {
            var code = ErrorCode.ToString(CultureInfo.InvariantCulture);
            hash.AddInt(errors.Count);
            foreach (var url in errors) hash.AddString(url.Replace("[ERRORCODE]", code, StringComparison.Ordinal));
            return;
        }
        var (system, inline, linear, media) = play;
        hash.AddString(system);
        hash.AddString(inline.Title);
        hash.AddString(inline.Advertiser);
        hash.AddInt(inline.PriceCents);
        hash.AddInt(linear.Seconds);
        hash.AddString(linear.ClickThrough);
        hash.AddString(media.Url);
        hash.AddInt(media.Bitrate);
    }
}
