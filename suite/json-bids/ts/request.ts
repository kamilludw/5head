/** The incoming dialect; fields the adapter has no use for are left out. */
export type BidRequest = {
  id?: string
  at?: number
  tmax?: number
  cur?: string[]
  bcat?: string[]
  badv?: string[]
  test?: number
  dooh?: Dooh
  device?: Device
  imp?: Imp[]
  source?: { schain?: { nodes: SupplyNode[] } }
}

export type Dooh = { id?: string; name?: string; venuetype?: string[]; publisher?: { id?: string } }
export type Device = { w?: number; h?: number; geo?: { lat?: number; lon?: number; country?: string; city?: string } }
export type SupplyNode = { asi: string; sid: string }

export type Imp = {
  id: string
  bidfloor?: number
  bidfloorcur?: string
  dt?: number
  qty?: { multiplier: number }
  video?: { mimes: string[]; minduration?: number; maxduration?: number; w?: number; h?: number }
  banner?: { mimes: string[]; w?: number; h?: number }
  pmp?: { private_auction?: number; deals?: Deal[] }
}

export type Deal = { id: string; bidfloor?: number; at?: number; wseat?: string[] }

/** Throws if the text is not JSON or a field has the wrong type. */
export function parseRequest(text: string): BidRequest {
  const request = object(JSON.parse(text))
  return {
    id: optional(request.id, string),
    at: optional(request.at, int),
    tmax: optional(request.tmax, int),
    cur: optional(request.cur, strings),
    bcat: optional(request.bcat, strings),
    badv: optional(request.badv, strings),
    test: optional(request.test, int),
    dooh: optional(request.dooh, decodeDooh),
    device: optional(request.device, decodeDevice),
    imp: optional(request.imp, (imps) => list(imps, decodeImp)),
    source: optional(request.source, decodeSource),
  }
}

function decodeDooh(json: unknown): Dooh {
  const { id, name, venuetype, publisher } = object(json)
  return {
    id: optional(id, string),
    name: optional(name, string),
    venuetype: optional(venuetype, strings),
    publisher: optional(publisher, (value) => ({ id: optional(object(value).id, string) })),
  }
}

function decodeDevice(json: unknown): Device {
  const { w, h, geo } = object(json)
  return { w: optional(w, int), h: optional(h, int), geo: optional(geo, decodeGeo) }
}

function decodeGeo(json: unknown): Device['geo'] {
  const { lat, lon, country, city } = object(json)
  return {
    lat: optional(lat, int),
    lon: optional(lon, int),
    country: optional(country, string),
    city: optional(city, string),
  }
}

function decodeSource(json: unknown): BidRequest['source'] {
  const { schain } = object(json)
  return { schain: optional(schain, (chain) => ({ nodes: list(object(chain).nodes, decodeNode) })) }
}

function decodeNode(json: unknown): SupplyNode {
  const { asi, sid } = object(json)
  return { asi: string(asi), sid: string(sid) }
}

function decodeImp(json: unknown): Imp {
  const imp = object(json)
  return {
    id: string(imp.id),
    bidfloor: optional(imp.bidfloor, int),
    bidfloorcur: optional(imp.bidfloorcur, string),
    dt: optional(imp.dt, int),
    qty: optional(imp.qty, (qty) => ({ multiplier: int(object(qty).multiplier) })),
    video: optional(imp.video, decodeVideo),
    banner: optional(imp.banner, decodeBanner),
    pmp: optional(imp.pmp, decodePmp),
  }
}

function decodeVideo(json: unknown): Imp['video'] {
  const { mimes, minduration, maxduration, w, h } = object(json)
  return {
    mimes: strings(mimes),
    minduration: optional(minduration, int),
    maxduration: optional(maxduration, int),
    w: optional(w, int),
    h: optional(h, int),
  }
}

function decodeBanner(json: unknown): Imp['banner'] {
  const { mimes, w, h } = object(json)
  return { mimes: strings(mimes), w: optional(w, int), h: optional(h, int) }
}

function decodePmp(json: unknown): Imp['pmp'] {
  const { private_auction, deals } = object(json)
  return {
    private_auction: optional(private_auction, int),
    deals: optional(deals, (items) => list(items, decodeDeal)),
  }
}

function decodeDeal(json: unknown): Deal {
  const { id, bidfloor, at, wseat } = object(json)
  return { id: string(id), bidfloor: optional(bidfloor, int), at: optional(at, int), wseat: optional(wseat, strings) }
}

function object(json: unknown): Record<string, unknown> {
  if (typeof json !== 'object' || json === null || Array.isArray(json)) throw new TypeError('expected an object')
  return json as Record<string, unknown>
}

function list<T>(json: unknown, decode: (item: unknown) => T): T[] {
  if (!Array.isArray(json)) throw new TypeError('expected an array')
  return json.map((item) => decode(item))
}

function strings(json: unknown): string[] {
  return list(json, string)
}

function string(json: unknown): string {
  if (typeof json !== 'string') throw new TypeError('expected a string')
  return json
}

function int(json: unknown): number {
  if (!Number.isSafeInteger(json)) throw new TypeError('expected an integer')
  return json as number
}

function optional<T>(json: unknown, decode: (json: unknown) => T): T | undefined {
  return json === undefined || json === null ? undefined : decode(json)
}
