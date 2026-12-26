import java.util.ArrayList;

final class AdReader {
    private final XmlReader xml;

    private AdReader(String text) {
        xml = new XmlReader(text);
    }

    /** Null if there is no ad. */
    static Ad read(String text) throws XmlException {
        return new AdReader(text).readDocument();
    }

    private Ad readDocument() throws XmlException {
        Ad ad = null;
        while (xml.nextChild() != null) {
            XmlReader.Tag tag;
            while ((tag = xml.nextChild()) != null) {
                if (tag.name().equals("Ad")) ad = readAd(xml.attribute(tag, "id"));
                else xml.skip();
            }
        }
        return ad;
    }

    private Ad readAd(String id) throws XmlException {
        Ad ad = null;
        XmlReader.Tag tag;
        while ((tag = xml.nextChild()) != null) {
            switch (tag.name()) {
                case "Wrapper" -> ad = readBody(id, true, xml.attribute(tag, "followAdditionalWrappers").equals("true"));
                case "InLine" -> ad = readBody(id, false, false);
                default -> xml.skip();
            }
        }
        return ad;
    }

    private Ad readBody(String id, boolean isWrapper, boolean mayFollow) throws XmlException {
        String system = "";
        var errors = new ArrayList<String>();
        var impressions = new ArrayList<String>();
        var linear = new Ad.Linear();
        String next = "";
        String title = "";
        String advertiser = "";
        int priceCents = 0;
        XmlReader.Tag tag;
        while ((tag = xml.nextChild()) != null) {
            switch (tag.name()) {
                case "AdSystem" -> system = xml.readText();
                case "Error" -> errors.add(xml.readText());
                case "Impression" -> impressions.add(xml.readText());
                case "Creatives" -> readLinear(linear);
                case String name when isWrapper && name.equals("VASTAdTagURI") -> next = xml.readText();
                case String name when !isWrapper && name.equals("AdTitle") -> title = xml.readText();
                case String name when !isWrapper && name.equals("Advertiser") -> advertiser = xml.readText();
                case String name when !isWrapper && name.equals("Pricing") -> priceCents = readPrice();
                default -> xml.skip();
            }
        }
        var body = isWrapper ? new Ad.Wrapper(next, mayFollow) : new Ad.Inline(title, advertiser, priceCents);
        return new Ad(id, system, errors, impressions, linear, body);
    }

    /** Reads the rest of the open element, and what is in the containers below it. */
    private void readLinear(Ad.Linear linear) throws XmlException {
        XmlReader.Tag tag;
        while ((tag = xml.nextChild()) != null) {
            switch (tag.name()) {
                case "Creative", "Linear", "TrackingEvents", "VideoClicks", "MediaFiles" -> readLinear(linear);
                case "Duration" -> linear.seconds = readDuration();
                case "ClickThrough" -> linear.clickThrough = xml.readText();
                case "Tracking" -> linear.trackings.add(new Ad.Tracking(xml.attribute(tag, "event"), xml.readText()));
                case "MediaFile" -> linear.media.add(readMedia(tag));
                default -> xml.skip();
            }
        }
    }

    private Ad.Media readMedia(XmlReader.Tag tag) throws XmlException {
        return new Ad.Media(
                xml.attribute(tag, "type"), xml.attribute(tag, "delivery").equals("streaming"),
                toWhole(xml.attribute(tag, "width")), toWhole(xml.attribute(tag, "height")), toWhole(xml.attribute(tag, "bitrate")),
                xml.readText());
    }

    private int toWhole(String digits) throws XmlException {
        try {
            return Integer.parseUnsignedInt(digits);
        } catch (NumberFormatException _) {
            throw xml.fail(XmlException.Fault.VALUE);
        }
    }

    private int readPrice() throws XmlException {
        String[] parts = xml.readText().split("\\.", -1);
        if (parts.length != 2 || parts[1].length() != 2) throw xml.fail(XmlException.Fault.VALUE);
        return toWhole(parts[0]) * 100 + toWhole(parts[1]);
    }

    private int readDuration() throws XmlException {
        String[] parts = xml.readText().split(":", -1);
        if (parts.length != 3) throw xml.fail(XmlException.Fault.VALUE);
        return (toWhole(parts[0]) * 60 + toWhole(parts[1])) * 60 + toWhole(parts[2]);
    }
}
