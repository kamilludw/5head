import { type Node, type Value, applyFilter, isTrue, member, textOf } from '../ts/engine.ts'

/** Later scopes are inner ones: they hide the names of earlier ones. */
export function render(template: Node[], scopes: Value[]): string {
  const renderer = new Renderer(scopes)
  renderer.renderAll(template)
  return renderer.html
}

class Renderer {
  html = ''
  private readonly scopes: Value[]

  constructor(scopes: Value[]) {
    this.scopes = [...scopes]
  }

  renderAll(nodes: Node[]): void {
    for (const node of nodes) this.render(node)
  }

  private render(node: Node): void {
    switch (node.kind) {
      case 'text':
        this.html += node.text
        break
      case 'output': {
        let value = this.lookup(node.path)
        if (value === undefined) break
        for (const filter of node.filters) value = applyFilter(filter, value)
        this.html += Bun.escapeHTML(textOf(value))
        break
      }
      case 'each': {
        const items = this.lookup(node.path)
        if (!Array.isArray(items)) break
        for (const item of items) {
          this.scopes.push(item)
          this.renderAll(node.body)
          this.scopes.pop()
        }
        break
      }
      case 'if':
        this.renderAll(isTrue(this.lookup(node.path)) ? node.yes : node.no)
        break
    }
  }

  private lookup(path: string[]): Value | undefined {
    let value = this.resolve(path[0]!)
    for (let i = 1; i < path.length && value !== undefined; i++) value = member(value, path[i]!)
    return value
  }

  private resolve(name: string): Value | undefined {
    if (name === 'this') return this.scopes.at(-1)
    for (let i = this.scopes.length - 1; i >= 0; i--) {
      const value = member(this.scopes[i]!, name)
      if (value !== undefined) return value
    }
    return undefined
  }
}
