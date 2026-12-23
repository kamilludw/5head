use serde::Deserialize;

/// The incoming dialect; fields the adapter has no use for are left out.
#[derive(Deserialize)]
pub struct BidRequest {
    pub id: Option<String>,
    pub at: Option<i64>,
    pub tmax: Option<i64>,
    pub cur: Option<Vec<String>>,
    pub bcat: Option<Vec<String>>,
    pub badv: Option<Vec<String>>,
    pub test: Option<i64>,
    pub dooh: Option<Dooh>,
    pub device: Option<Device>,
    pub imp: Option<Vec<Imp>>,
    pub source: Option<Source>,
}

#[derive(Deserialize)]
pub struct Dooh {
    pub id: Option<String>,
    pub name: Option<String>,
    pub venuetype: Option<Vec<String>>,
    pub publisher: Option<Publisher>,
}

#[derive(Deserialize)]
pub struct Publisher {
    pub id: Option<String>,
}

#[derive(Default, Deserialize)]
pub struct Device {
    pub w: Option<i64>,
    pub h: Option<i64>,
    pub geo: Option<Geo>,
}

#[derive(Default, Deserialize)]
pub struct Geo {
    pub lat: Option<i64>,
    pub lon: Option<i64>,
    pub country: Option<String>,
    pub city: Option<String>,
}

#[derive(Deserialize)]
pub struct Source {
    pub schain: Option<SupplyChain>,
}

#[derive(Deserialize)]
pub struct SupplyChain {
    pub nodes: Vec<SupplyNode>,
}

#[derive(Deserialize)]
pub struct SupplyNode {
    pub asi: String,
    pub sid: String,
}

#[derive(Deserialize)]
pub struct Imp {
    pub id: String,
    pub bidfloor: Option<i64>,
    pub bidfloorcur: Option<String>,
    pub dt: Option<i64>,
    pub qty: Option<Quantity>,
    pub video: Option<Video>,
    pub banner: Option<Banner>,
    pub pmp: Option<Pmp>,
}

#[derive(Deserialize)]
pub struct Quantity {
    pub multiplier: i64,
}

#[derive(Deserialize)]
pub struct Video {
    pub mimes: Vec<String>,
    pub minduration: Option<i64>,
    pub maxduration: Option<i64>,
    pub w: Option<i64>,
    pub h: Option<i64>,
}

#[derive(Deserialize)]
pub struct Banner {
    pub mimes: Vec<String>,
    pub w: Option<i64>,
    pub h: Option<i64>,
}

#[derive(Default, Deserialize)]
pub struct Pmp {
    pub private_auction: Option<i64>,
    pub deals: Option<Vec<Deal>>,
}

#[derive(Deserialize)]
pub struct Deal {
    pub id: String,
    pub bidfloor: Option<i64>,
    pub at: Option<i64>,
    pub wseat: Option<Vec<String>>,
}
