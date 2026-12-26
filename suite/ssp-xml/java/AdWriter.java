final class AdWriter {
    private final XmlWriter xml;

    private AdWriter(XmlWriter.Style style) {
        xml = new XmlWriter(style);
    }

    /** @param ad null for an empty response */
    static String write(Ad ad, XmlWriter.Style style) {
        var writer = new AdWriter(style);
        writer.xml.start("VAST", new Attribute("version", "4.2"));
        if (ad != null) writer.writeAd(ad);
        writer.xml.end();
        return writer.xml.toString();
    }

    private void writeAd(Ad ad) {
        xml.raw("<!-- <Ad> \"" + ad.id() + "\" -->");
        xml.start("Ad", new Attribute("id", ad.id()));
        switch (ad.body()) {
            case Ad.Wrapper(String next, boolean mayFollow) -> {
                xml.start("Wrapper", new Attribute("followAdditionalWrappers", String.valueOf(mayFollow)));
                writeCommon(ad);
                xml.url("VASTAdTagURI", next);
                writeLinear(ad.linear(), false);
            }
            case Ad.Inline(String title, String advertiser, int priceCents) -> {
                xml.start("InLine");
                writeCommon(ad);
                xml.element("AdTitle", title);
                xml.element("Advertiser", advertiser);
                xml.element("Pricing", "%d.%02d".formatted(priceCents / 100, priceCents % 100), new Attribute("model", "CPM"));
                writeLinear(ad.linear(), true);
                writeExtensions();
            }
        }
        xml.end();
        xml.end();
    }

    private void writeCommon(Ad ad) {
        xml.element("AdSystem", ad.system());
        for (var url : ad.errors()) xml.url("Error", url);
        for (var url : ad.impressions()) xml.url("Impression", url);
    }

    private void writeLinear(Ad.Linear linear, boolean isInline) {
        xml.start("Creatives");
        xml.start("Creative");
        xml.start("Linear");
        if (isInline) {
            int s = linear.seconds;
            xml.element("Duration", "%02d:%02d:%02d".formatted(s / 3600, s / 60 % 60, s % 60));
        }
        xml.start("TrackingEvents");
        for (var tracking : linear.trackings) xml.url("Tracking", tracking.url(), new Attribute("event", tracking.event()));
        xml.end();
        if (isInline) {
            xml.start("VideoClicks");
            xml.url("ClickThrough", linear.clickThrough);
            xml.end();
            xml.start("MediaFiles");
            for (var media : linear.media) {
                xml.url(
                        "MediaFile", media.url(),
                        new Attribute("delivery", media.streaming() ? "streaming" : "progressive"),
                        new Attribute("type", media.kind()),
                        new Attribute("width", String.valueOf(media.width())),
                        new Attribute("height", String.valueOf(media.height())),
                        new Attribute("bitrate", String.valueOf(media.bitrate())));
            }
            xml.end();
        }
        for (int n = 0; n < 3; n++) xml.end();
    }

    private void writeExtensions() {
        xml.start("Extensions");
        xml.raw("<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>");
        xml.raw("<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>");
        xml.end();
    }
}
