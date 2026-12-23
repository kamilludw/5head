import { type Ad, type Inline, type Linear, type Media, type Wrapper, formatDuration, formatPrice } from '../ts/ad.ts'

type Node = Bun.XML.NodeInput
type Element = Bun.XML.Value

// --- Writing

function node(name: string, children: Node['children'], attributes?: Node['attributes']): Node {
  return { name, attributes, children }
}

/** The reader knows none of this. */
const EXTENSION = node(
  'Extension',
  [
    { comment: ' none of this is known ' },
    node('Note', [], { priority: 'low', text: 'a > b' }),
    node('Rules', [node('Rule', ['1 < 2']), node('Rule', [])]),
  ],
  { type: 'notes' },
)

/** Without an ad the document is an empty response. */
export function writeDocument(ad: Ad | undefined): string {
  const children = ad === undefined ? [] : [{ comment: ` <Ad> "${ad.id}" ` }, adNode(ad)]
  return `<?xml version="1.0" encoding="UTF-8"?>\n${Bun.XML.stringify(node('VAST', children, { version: '4.2' }), null, 2)}\n`
}

function adNode({ id, system, errors, impressions, linear, body }: Ad): Node {
  const children = [
    node('AdSystem', [system]),
    ...errors.map((url) => node('Error', [url])),
    ...impressions.map((url) => node('Impression', [url])),
  ]
  if (body.kind === 'wrapper') {
    children.push(node('VASTAdTagURI', [body.next]), creativesNode(linear, false))
    return node('Ad', [node('Wrapper', children, { followAdditionalWrappers: body.mayFollow })], { id })
  }
  children.push(
    node('AdTitle', [body.title]),
    node('Advertiser', [body.advertiser]),
    node('Pricing', [formatPrice(body.priceCents)], { model: 'CPM' }),
    creativesNode(linear, true),
    node('Extensions', [EXTENSION]),
  )
  return node('Ad', [node('InLine', children)], { id })
}

function creativesNode({ seconds, clickThrough, trackings, media }: Linear, isInline: boolean): Node {
  const children = [node('TrackingEvents', trackings.map(({ event, url }) => node('Tracking', [url], { event })))]
  if (isInline) {
    children.unshift(node('Duration', [formatDuration(seconds)]))
    children.push(node('VideoClicks', [node('ClickThrough', [clickThrough])]), node('MediaFiles', media.map(mediaNode)))
  }
  return node('Creatives', [node('Creative', [node('Linear', children)])])
}

function mediaNode({ type, streaming, width, height, bitrate, url }: Media): Node {
  const delivery = streaming ? 'streaming' : 'progressive'
  return node('MediaFile', [url], { delivery, type, width, height, bitrate })
}

// --- Reading

/** An attribute that is missing, or a number, price or length that is none. */
export class ValueError extends Error {}

const LINEAR = ['Creatives', 'Creative', 'Linear']

/** The elements at the end of a path of names. */
function find(from: Element, ...path: string[]): Element[] {
  let found = [from]
  for (const name of path) found = found.flatMap<Element>((element) => (typeof element === 'string' ? [] : (element[name] ?? [])))
  return found
}

function textOf(element: Element): string {
  const text = typeof element === 'string' ? element : element['#text']
  return typeof text === 'string' ? text.trim() : ''
}

/** The text of the last element at the end of a path, or an empty one. */
function findText(from: Element, ...path: string[]): string {
  return find(from, ...path).map(textOf).at(-1) ?? ''
}

function attribute(element: Element, name: string): string {
  const value = typeof element === 'string' ? undefined : element[`@${name}`]
  if (typeof value !== 'string') throw new ValueError(`no ${name}`)
  return value
}

/** Undefined if there is no ad. Throws a SyntaxError or a ValueError. */
export function readDocument(text: string): Ad | undefined {
  return find(Bun.XML.parse(text), 'VAST', 'Ad').flatMap(readAds).at(-1)
}

function readAds(element: Element): Ad[] {
  const id = attribute(element, 'id')
  const wrappers = find(element, 'Wrapper').map((body) => {
    const mayFollow = attribute(body, 'followAdditionalWrappers') === 'true'
    return readBody(body, id, { kind: 'wrapper', next: findText(body, 'VASTAdTagURI'), mayFollow })
  })
  const inlines = find(element, 'InLine').map((body) => {
    const priceCents = find(body, 'Pricing').map(readPrice).at(-1) ?? 0
    const title = findText(body, 'AdTitle')
    return readBody(body, id, { kind: 'inline', title, advertiser: findText(body, 'Advertiser'), priceCents })
  })
  return [...wrappers, ...inlines]
}

function readBody(element: Element, id: string, body: Wrapper | Inline): Ad {
  return {
    id,
    system: findText(element, 'AdSystem'),
    errors: find(element, 'Error').map(textOf),
    impressions: find(element, 'Impression').map(textOf),
    linear: {
      seconds: find(element, ...LINEAR, 'Duration').map(readDuration).at(-1) ?? 0,
      clickThrough: findText(element, ...LINEAR, 'VideoClicks', 'ClickThrough'),
      trackings: find(element, ...LINEAR, 'TrackingEvents', 'Tracking').map((tracking) => ({
        event: attribute(tracking, 'event'),
        url: textOf(tracking),
      })),
      media: find(element, ...LINEAR, 'MediaFiles', 'MediaFile').map(readMedia),
    },
    body,
  }
}

function readMedia(element: Element): Media {
  return {
    type: attribute(element, 'type'),
    streaming: attribute(element, 'delivery') === 'streaming',
    width: toWhole(attribute(element, 'width')),
    height: toWhole(attribute(element, 'height')),
    bitrate: toWhole(attribute(element, 'bitrate')),
    url: textOf(element),
  }
}

function toWhole(digits: string): number {
  if (!/^[0-9]+$/.test(digits)) throw new ValueError(`not a number: ${digits}`)
  return Number(digits)
}

function readPrice(element: Element): number {
  const [whole, cents, more] = textOf(element).split('.')
  if (whole === undefined || cents?.length !== 2 || more !== undefined) throw new ValueError('not a price')
  return toWhole(whole) * 100 + toWhole(cents)
}

function readDuration(element: Element): number {
  const [hours, minutes, seconds, more] = textOf(element).split(':')
  if (hours === undefined || minutes === undefined || seconds === undefined || more !== undefined) throw new ValueError('not a length')
  return (toWhole(hours) * 60 + toWhole(minutes)) * 60 + toWhole(seconds)
}
