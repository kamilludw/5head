use crate::xml::{Fault, Result, Style, Tag, XmlReader, XmlWriter};

pub struct Tracking {
    pub event: String,
    pub url: String,
}

pub struct Media {
    pub kind: String,
    pub streaming: bool,
    pub width: u32,
    pub height: u32,
    pub bitrate: u32,
    pub url: String,
}

/// A wrapper's has trackings only.
#[derive(Default)]
pub struct Linear {
    pub seconds: u32,
    pub click_through: String,
    pub trackings: Vec<Tracking>,
    pub media: Vec<Media>,
}

pub struct Inline {
    pub title: String,
    pub advertiser: String,
    pub price_cents: u32,
}

pub enum Body {
    Wrapper { next: String, may_follow: bool },
    Inline(Inline),
}

pub struct Ad {
    pub id: String,
    pub system: String,
    pub errors: Vec<String>,
    pub impressions: Vec<String>,
    pub linear: Linear,
    pub body: Body,
}

// --- Writing

/// Without an ad the document is an empty response.
pub fn write_document(ad: Option<&Ad>, style: Style) -> String {
    let mut xml = XmlWriter::new(style);
    xml.start("VAST", &[("version", "4.2")]);
    if let Some(ad) = ad {
        ad.write(&mut xml);
    }
    xml.end();
    xml.into_text()
}

impl Ad {
    fn write(&self, xml: &mut XmlWriter) {
        xml.raw(&format!("<!-- <Ad> \"{}\" -->", self.id));
        xml.start("Ad", &[("id", &self.id)]);
        match &self.body {
            Body::Wrapper { may_follow, .. } => {
                xml.start("Wrapper", &[("followAdditionalWrappers", &may_follow.to_string())]);
            }
            Body::Inline(_) => xml.start("InLine", &[]),
        }
        xml.element("AdSystem", &self.system, &[]);
        for url in &self.errors {
            xml.url("Error", url, &[]);
        }
        for url in &self.impressions {
            xml.url("Impression", url, &[]);
        }
        match &self.body {
            Body::Wrapper { next, .. } => {
                xml.url("VASTAdTagURI", next, &[]);
                self.linear.write(xml, false);
            }
            Body::Inline(Inline { title, advertiser, price_cents }) => {
                xml.element("AdTitle", title, &[]);
                xml.element("Advertiser", advertiser, &[]);
                let price = format!("{}.{:02}", price_cents / 100, price_cents % 100);
                xml.element("Pricing", &price, &[("model", "CPM")]);
                self.linear.write(xml, true);
                write_extensions(xml);
            }
        }
        xml.end();
        xml.end();
    }
}

impl Linear {
    fn write(&self, xml: &mut XmlWriter, is_inline: bool) {
        for name in ["Creatives", "Creative", "Linear"] {
            xml.start(name, &[]);
        }
        if is_inline {
            let s = self.seconds;
            xml.element("Duration", &format!("{:02}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60), &[]);
        }
        xml.start("TrackingEvents", &[]);
        for Tracking { event, url } in &self.trackings {
            xml.url("Tracking", url, &[("event", event)]);
        }
        xml.end();
        if is_inline {
            xml.start("VideoClicks", &[]);
            xml.url("ClickThrough", &self.click_through, &[]);
            xml.end();
            xml.start("MediaFiles", &[]);
            for media in &self.media {
                let attributes = [
                    ("delivery", if media.streaming { "streaming" } else { "progressive" }),
                    ("type", &media.kind),
                    ("width", &media.width.to_string()),
                    ("height", &media.height.to_string()),
                    ("bitrate", &media.bitrate.to_string()),
                ];
                xml.url("MediaFile", &media.url, &attributes);
            }
            xml.end();
        }
        for _ in 0..3 {
            xml.end();
        }
    }
}

fn write_extensions(xml: &mut XmlWriter) {
    xml.start("Extensions", &[]);
    xml.raw("<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>");
    xml.raw("<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>");
    xml.end();
}

// --- Reading

/// `None` if there is no ad.
pub fn read_document(text: &str) -> Result<Option<Ad>> {
    let mut reader = XmlReader::new(text);
    let mut ad = None;
    while reader.next_child()?.is_some() {
        while let Some(tag) = reader.next_child()? {
            if tag.name == "Ad" {
                let id = reader.attribute(&tag, "id")?;
                ad = read_ad(&mut reader, id)?;
            } else {
                reader.skip()?;
            }
        }
    }
    Ok(ad)
}

fn read_ad(reader: &mut XmlReader, id: &str) -> Result<Option<Ad>> {
    let mut ad = None;
    while let Some(tag) = reader.next_child()? {
        match tag.name {
            "Wrapper" => {
                let may_follow = reader.attribute(&tag, "followAdditionalWrappers")? == "true";
                ad = Some(read_body(reader, id, Body::Wrapper { next: String::new(), may_follow })?);
            }
            "InLine" => {
                let inline = Inline { title: String::new(), advertiser: String::new(), price_cents: 0 };
                ad = Some(read_body(reader, id, Body::Inline(inline))?);
            }
            _ => reader.skip()?,
        }
    }
    Ok(ad)
}

fn read_body(reader: &mut XmlReader, id: &str, body: Body) -> Result<Ad> {
    let mut ad = Ad {
        id: id.into(),
        system: String::new(),
        errors: Vec::new(),
        impressions: Vec::new(),
        linear: Linear::default(),
        body,
    };
    while let Some(tag) = reader.next_child()? {
        match (tag.name, &mut ad.body) {
            ("AdSystem", _) => ad.system = reader.read_text()?,
            ("Error", _) => ad.errors.push(reader.read_text()?),
            ("Impression", _) => ad.impressions.push(reader.read_text()?),
            ("Creatives", _) => read_linear(reader, &mut ad.linear)?,
            ("VASTAdTagURI", Body::Wrapper { next, .. }) => *next = reader.read_text()?,
            ("AdTitle", Body::Inline(inline)) => inline.title = reader.read_text()?,
            ("Advertiser", Body::Inline(inline)) => inline.advertiser = reader.read_text()?,
            ("Pricing", Body::Inline(inline)) => inline.price_cents = read_price(reader)?,
            _ => reader.skip()?,
        }
    }
    Ok(ad)
}

/// Reads the rest of the open element, and what is in the containers below it.
fn read_linear(reader: &mut XmlReader, linear: &mut Linear) -> Result<()> {
    while let Some(tag) = reader.next_child()? {
        match tag.name {
            "Creative" | "Linear" | "TrackingEvents" | "VideoClicks" | "MediaFiles" => read_linear(reader, linear)?,
            "Duration" => linear.seconds = read_duration(reader)?,
            "ClickThrough" => linear.click_through = reader.read_text()?,
            "Tracking" => {
                let event = reader.attribute(&tag, "event")?.into();
                linear.trackings.push(Tracking { event, url: reader.read_text()? });
            }
            "MediaFile" => linear.media.push(read_media(reader, &tag)?),
            _ => reader.skip()?,
        }
    }
    Ok(())
}

fn read_media(reader: &mut XmlReader, tag: &Tag) -> Result<Media> {
    Ok(Media {
        kind: reader.attribute(tag, "type")?.into(),
        streaming: reader.attribute(tag, "delivery")? == "streaming",
        width: to_whole(reader, reader.attribute(tag, "width")?)?,
        height: to_whole(reader, reader.attribute(tag, "height")?)?,
        bitrate: to_whole(reader, reader.attribute(tag, "bitrate")?)?,
        url: reader.read_text()?,
    })
}

fn to_whole(reader: &XmlReader, digits: &str) -> Result<u32> {
    digits.parse().map_err(|_| reader.error(Fault::Value))
}

fn read_price(reader: &mut XmlReader) -> Result<u32> {
    let text = reader.read_text()?;
    match text.split_once('.') {
        Some((whole, cents)) if cents.len() == 2 => Ok(to_whole(reader, whole)? * 100 + to_whole(reader, cents)?),
        _ => Err(reader.error(Fault::Value)),
    }
}

fn read_duration(reader: &mut XmlReader) -> Result<u32> {
    let text = reader.read_text()?;
    let parts: Vec<&str> = text.split(':').collect();
    let [hours, minutes, seconds] = parts[..] else { return Err(reader.error(Fault::Value)) };
    Ok((to_whole(reader, hours)? * 60 + to_whole(reader, minutes)?) * 60 + to_whole(reader, seconds)?)
}
