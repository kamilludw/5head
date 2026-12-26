using System.Globalization;

internal readonly record struct Tracking(string Event, string Url);

internal sealed record Media(string Kind, bool Streaming, int Width, int Height, int Bitrate, string Url);

/// <summary>What a creative holds; a wrapper's has trackings only.</summary>
internal sealed class Linear
{
    public int Seconds { get; set; }
    public string ClickThrough { get; set; } = "";
    public List<Tracking> Trackings { get; init; } = [];
    public List<Media> Media { get; init; } = [];
}

internal abstract record Body;

internal sealed record Wrapper(string Next, bool MayFollow) : Body;

internal sealed record Inline(string Title, string Advertiser, int PriceCents) : Body;

internal sealed record Ad(string Id, string System, List<string> Errors, List<string> Impressions, Linear Linear, Body Body);

internal static class AdWriter
{
    /// <summary>Without an ad the document is an empty response.</summary>
    public static string Write(Ad? ad, Style style)
    {
        var xml = new XmlWriter(style);
        xml.Start("VAST", ("version", "4.2"));
        if (ad is not null) WriteAd(xml, ad);
        xml.End();
        return xml.ToString();
    }

    private static void WriteAd(XmlWriter xml, Ad ad)
    {
        xml.Raw($"<!-- <Ad> \"{ad.Id}\" -->");
        xml.Start("Ad", ("id", ad.Id));
        if (ad.Body is Wrapper { MayFollow: var mayFollow }) xml.Start("Wrapper", ("followAdditionalWrappers", mayFollow ? "true" : "false"));
        else xml.Start("InLine");
        xml.Element("AdSystem", ad.System);
        foreach (var url in ad.Errors) xml.Url("Error", url);
        foreach (var url in ad.Impressions) xml.Url("Impression", url);
        switch (ad.Body)
        {
            case Wrapper wrapper:
                xml.Url("VASTAdTagURI", wrapper.Next);
                WriteLinear(xml, ad.Linear, isInline: false);
                break;
            case Inline(var title, var advertiser, var priceCents):
                xml.Element("AdTitle", title);
                xml.Element("Advertiser", advertiser);
                xml.Element("Pricing", $"{priceCents / 100}.{priceCents % 100:D2}", ("model", "CPM"));
                WriteLinear(xml, ad.Linear, isInline: true);
                WriteExtensions(xml);
                break;
        }
        xml.End();
        xml.End();
    }

    private static void WriteLinear(XmlWriter xml, Linear linear, bool isInline)
    {
        xml.Start("Creatives");
        xml.Start("Creative");
        xml.Start("Linear");
        if (isInline)
        {
            var s = linear.Seconds;
            xml.Element("Duration", $"{s / 3600:D2}:{s / 60 % 60:D2}:{s % 60:D2}");
        }
        xml.Start("TrackingEvents");
        foreach (var (name, url) in linear.Trackings) xml.Url("Tracking", url, ("event", name));
        xml.End();
        if (isInline)
        {
            xml.Start("VideoClicks");
            xml.Url("ClickThrough", linear.ClickThrough);
            xml.End();
            xml.Start("MediaFiles");
            foreach (var media in linear.Media)
            {
                xml.Url(
                    "MediaFile", media.Url,
                    ("delivery", media.Streaming ? "streaming" : "progressive"),
                    ("type", media.Kind),
                    ("width", media.Width.ToString(CultureInfo.InvariantCulture)),
                    ("height", media.Height.ToString(CultureInfo.InvariantCulture)),
                    ("bitrate", media.Bitrate.ToString(CultureInfo.InvariantCulture)));
            }
            xml.End();
        }
        for (var n = 0; n < 3; n++) xml.End();
    }

    private static void WriteExtensions(XmlWriter xml)
    {
        xml.Start("Extensions");
        xml.Raw("<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>");
        xml.Raw("<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>");
        xml.End();
    }
}

internal sealed class AdReader(string text)
{
    private readonly XmlReader xml = new(text);

    /// <summary>Null if there is no ad.</summary>
    /// <exception cref="XmlFaultException">The text is faulty.</exception>
    public Ad? ReadDocument()
    {
        Ad? ad = null;
        while (xml.NextChild() is not null)
        {
            while (xml.NextChild() is { } tag)
            {
                if (tag.Name.Span is "Ad") ad = ReadAd(xml.Attribute(tag, "id").ToString());
                else xml.Skip();
            }
        }
        return ad;
    }

    private Ad? ReadAd(string id)
    {
        Ad? ad = null;
        while (xml.NextChild() is { } tag)
        {
            switch (tag.Name.Span)
            {
                case "Wrapper":
                    ad = ReadBody(id, xml.Attribute(tag, "followAdditionalWrappers") is "true");
                    break;
                case "InLine":
                    ad = ReadBody(id, null);
                    break;
                default:
                    xml.Skip();
                    break;
            }
        }
        return ad;
    }

    /// <param name="mayFollow">Null for an inline ad.</param>
    private Ad ReadBody(string id, bool? mayFollow)
    {
        var isWrapper = mayFollow is not null;
        var (system, next, title, advertiser, priceCents) = ("", "", "", "", 0);
        List<string> errors = [];
        List<string> impressions = [];
        var linear = new Linear();
        while (xml.NextChild() is { } tag)
        {
            switch (tag.Name.Span)
            {
                case "AdSystem":
                    system = xml.ReadText();
                    break;
                case "Error":
                    errors.Add(xml.ReadText());
                    break;
                case "Impression":
                    impressions.Add(xml.ReadText());
                    break;
                case "Creatives":
                    ReadLinear(linear);
                    break;
                case "VASTAdTagURI" when isWrapper:
                    next = xml.ReadText();
                    break;
                case "AdTitle" when !isWrapper:
                    title = xml.ReadText();
                    break;
                case "Advertiser" when !isWrapper:
                    advertiser = xml.ReadText();
                    break;
                case "Pricing" when !isWrapper:
                    priceCents = ReadPrice();
                    break;
                default:
                    xml.Skip();
                    break;
            }
        }
        Body body = mayFollow is { } more ? new Wrapper(next, more) : new Inline(title, advertiser, priceCents);
        return new Ad(id, system, errors, impressions, linear, body);
    }

    /// <summary>Reads the rest of the open element, and what is in the containers below it.</summary>
    private void ReadLinear(Linear linear)
    {
        while (xml.NextChild() is { } tag)
        {
            switch (tag.Name.Span)
            {
                case "Creative" or "Linear" or "TrackingEvents" or "VideoClicks" or "MediaFiles":
                    ReadLinear(linear);
                    break;
                case "Duration":
                    linear.Seconds = ReadDuration();
                    break;
                case "ClickThrough":
                    linear.ClickThrough = xml.ReadText();
                    break;
                case "Tracking":
                    linear.Trackings.Add(new Tracking(xml.Attribute(tag, "event").ToString(), xml.ReadText()));
                    break;
                case "MediaFile":
                    linear.Media.Add(ReadMedia(tag));
                    break;
                default:
                    xml.Skip();
                    break;
            }
        }
    }

    private Media ReadMedia(Tag tag) => new(
        xml.Attribute(tag, "type").ToString(), xml.Attribute(tag, "delivery") is "streaming",
        ToWhole(xml.Attribute(tag, "width")), ToWhole(xml.Attribute(tag, "height")), ToWhole(xml.Attribute(tag, "bitrate")),
        xml.ReadText());

    private int ToWhole(ReadOnlySpan<char> digits) =>
        int.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var number) ? number : throw xml.Fail(Fault.Value);

    private int ReadPrice() => xml.ReadText().Split('.') switch
    {
        [var whole, { Length: 2 } cents] => ToWhole(whole) * 100 + ToWhole(cents),
        _ => throw xml.Fail(Fault.Value),
    };

    private int ReadDuration() => xml.ReadText().Split(':') switch
    {
        [var hours, var minutes, var seconds] => (ToWhole(hours) * 60 + ToWhole(minutes)) * 60 + ToWhole(seconds),
        _ => throw xml.Fail(Fault.Value),
    };
}
