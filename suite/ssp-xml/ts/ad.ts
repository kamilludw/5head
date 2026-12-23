import { type Style, type Tag, XmlReader, XmlWriter } from './xml.ts'

export type Tracking = { event: string; url: string }
export type Media = { type: string; streaming: boolean; width: number; height: number; bitrate: number; url: string }

/** A wrapper's has trackings only. */
export type Linear = { seconds: number; clickThrough: string; trackings: Tracking[]; media: Media[] }

export type Wrapper = { kind: 'wrapper'; next: string; mayFollow: boolean }
export type Inline = { kind: 'inline'; title: string; advertiser: string; priceCents: number }

export type Ad = {
  id: string
  system: string
  errors: string[]
  impressions: string[]
  linear: Linear
  body: Wrapper | Inline
}

// --- Writing

/** Without an ad the document is an empty response. */
export function writeDocument(ad: Ad | undefined, style: Style): string {
  const xml = new XmlWriter(style)
  xml.start('VAST', [['version', '4.2']])
  if (ad !== undefined) writeAd(xml, ad)
  xml.end()
  return xml.text
}

function writeAd(xml: XmlWriter, { id, system, errors, impressions, linear, body }: Ad): void {
  xml.raw(`<!-- <Ad> "${id}" -->`)
  xml.start('Ad', [['id', id]])
  if (body.kind === 'wrapper') xml.start('Wrapper', [['followAdditionalWrappers', String(body.mayFollow)]])
  else xml.start('InLine')
  xml.element('AdSystem', system)
  for (const url of errors) xml.url('Error', url)
  for (const url of impressions) xml.url('Impression', url)
  if (body.kind === 'wrapper') {
    xml.url('VASTAdTagURI', body.next)
    writeLinear(xml, linear, false)
  } else {
    xml.element('AdTitle', body.title)
    xml.element('Advertiser', body.advertiser)
    xml.element('Pricing', formatPrice(body.priceCents), [['model', 'CPM']])
    writeLinear(xml, linear, true)
    writeExtensions(xml)
  }
  xml.end()
  xml.end()
}

function writeLinear(xml: XmlWriter, { seconds, clickThrough, trackings, media }: Linear, isInline: boolean): void {
  for (const name of ['Creatives', 'Creative', 'Linear']) xml.start(name)
  if (isInline) xml.element('Duration', formatDuration(seconds))
  xml.start('TrackingEvents')
  for (const { event, url } of trackings) xml.url('Tracking', url, [['event', event]])
  xml.end()
  if (isInline) {
    xml.start('VideoClicks')
    xml.url('ClickThrough', clickThrough)
    xml.end()
    xml.start('MediaFiles')
    for (const { type, streaming, width, height, bitrate, url } of media) {
      xml.url('MediaFile', url, [
        ['delivery', streaming ? 'streaming' : 'progressive'],
        ['type', type],
        ['width', String(width)],
        ['height', String(height)],
        ['bitrate', String(bitrate)],
      ])
    }
    xml.end()
  }
  for (let n = 0; n < 3; n++) xml.end()
}

function writeExtensions(xml: XmlWriter): void {
  xml.start('Extensions')
  xml.raw("<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>")
  xml.raw('<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>')
  xml.end()
}

function twoDigits(n: number): string {
  return String(n).padStart(2, '0')
}

export function formatPrice(cents: number): string {
  return `${Math.floor(cents / 100)}.${twoDigits(cents % 100)}`
}

export function formatDuration(seconds: number): string {
  return `${twoDigits(Math.floor(seconds / 3600))}:${twoDigits(Math.floor(seconds / 60) % 60)}:${twoDigits(seconds % 60)}`
}

// --- Reading

/** Undefined if there is no ad. Throws an XmlError. */
export function readDocument(text: string): Ad | undefined {
  const reader = new XmlReader(text)
  let ad: Ad | undefined
  for (let root = reader.nextChild(); root !== undefined; root = reader.nextChild()) {
    for (let tag = reader.nextChild(); tag !== undefined; tag = reader.nextChild()) {
      if (tag.name === 'Ad') ad = readAd(reader, reader.attribute(tag, 'id')) ?? ad
      else reader.skip()
    }
  }
  return ad
}

function readAd(reader: XmlReader, id: string): Ad | undefined {
  let ad: Ad | undefined
  for (let tag = reader.nextChild(); tag !== undefined; tag = reader.nextChild()) {
    if (tag.name === 'Wrapper') {
      const mayFollow = reader.attribute(tag, 'followAdditionalWrappers') === 'true'
      ad = readBody(reader, id, { kind: 'wrapper', next: '', mayFollow })
    } else if (tag.name === 'InLine') {
      ad = readBody(reader, id, { kind: 'inline', title: '', advertiser: '', priceCents: 0 })
    } else {
      reader.skip()
    }
  }
  return ad
}

function readBody(reader: XmlReader, id: string, body: Wrapper | Inline): Ad {
  const linear: Linear = { seconds: 0, clickThrough: '', trackings: [], media: [] }
  const ad: Ad = { id, system: '', errors: [], impressions: [], linear, body }
  for (let tag = reader.nextChild(); tag !== undefined; tag = reader.nextChild()) {
    if (tag.name === 'AdSystem') ad.system = reader.readText()
    else if (tag.name === 'Error') ad.errors.push(reader.readText())
    else if (tag.name === 'Impression') ad.impressions.push(reader.readText())
    else if (tag.name === 'Creatives') readLinear(reader, linear)
    else if (body.kind === 'wrapper' && tag.name === 'VASTAdTagURI') body.next = reader.readText()
    else if (body.kind === 'inline' && tag.name === 'AdTitle') body.title = reader.readText()
    else if (body.kind === 'inline' && tag.name === 'Advertiser') body.advertiser = reader.readText()
    else if (body.kind === 'inline' && tag.name === 'Pricing') body.priceCents = readPrice(reader)
    else reader.skip()
  }
  return ad
}

/** Reads the rest of the open element, and what is in the containers below it. */
function readLinear(reader: XmlReader, linear: Linear): void {
  for (let tag = reader.nextChild(); tag !== undefined; tag = reader.nextChild()) {
    switch (tag.name) {
      case 'Creative':
      case 'Linear':
      case 'TrackingEvents':
      case 'VideoClicks':
      case 'MediaFiles':
        readLinear(reader, linear)
        break
      case 'Duration':
        linear.seconds = readDuration(reader)
        break
      case 'ClickThrough':
        linear.clickThrough = reader.readText()
        break
      case 'Tracking':
        linear.trackings.push({ event: reader.attribute(tag, 'event'), url: reader.readText() })
        break
      case 'MediaFile':
        linear.media.push(readMedia(reader, tag))
        break
      default:
        reader.skip()
    }
  }
}

function readMedia(reader: XmlReader, tag: Tag): Media {
  return {
    type: reader.attribute(tag, 'type'),
    streaming: reader.attribute(tag, 'delivery') === 'streaming',
    width: toWhole(reader, reader.attribute(tag, 'width')),
    height: toWhole(reader, reader.attribute(tag, 'height')),
    bitrate: toWhole(reader, reader.attribute(tag, 'bitrate')),
    url: reader.readText(),
  }
}

function toWhole(reader: XmlReader, digits: string): number {
  if (digits === '') throw reader.error('value')
  let n = 0
  for (let i = 0; i < digits.length; i++) {
    const digit = digits.charCodeAt(i) - 48
    if (digit < 0 || digit > 9) throw reader.error('value')
    n = n * 10 + digit
  }
  return n
}

function readPrice(reader: XmlReader): number {
  const [whole, cents, more] = reader.readText().split('.')
  if (whole === undefined || cents?.length !== 2 || more !== undefined) throw reader.error('value')
  return toWhole(reader, whole) * 100 + toWhole(reader, cents)
}

function readDuration(reader: XmlReader): number {
  const [hours, minutes, seconds, more] = reader.readText().split(':')
  if (hours === undefined || minutes === undefined || seconds === undefined || more !== undefined) throw reader.error('value')
  return (toWhole(reader, hours) * 60 + toWhole(reader, minutes)) * 60 + toWhole(reader, seconds)
}
