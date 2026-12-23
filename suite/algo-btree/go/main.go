package main

import (
	"slices"

	lib "fivehead/lib/go"
)

const (
	degree  = 16
	minKeys = degree - 1
	maxKeys = 2*degree - 1

	keySpace  = 150_000
	loads     = 90_000
	churns    = 150_000
	scans     = 750
	scanWidth = 2000
)

// node has in children[k] what lies between keys[k-1] and keys[k]; a leaf has no children.
type node struct {
	keys     []int
	values   []int
	children []*node
}

func (n *node) isLeaf() bool { return len(n.children) == 0 }

func (n *node) get(key int) (value int, found bool) {
	at, isHere := slices.BinarySearch(n.keys, key)
	if isHere {
		return n.values[at], true
	}
	if n.isLeaf() {
		return 0, false
	}
	return n.children[at].get(key)
}

// insert returns the value replaced. It may leave the node with one key too many.
func (n *node) insert(key, value int) (replaced int, found bool) {
	at, isHere := slices.BinarySearch(n.keys, key)
	if isHere {
		replaced = n.values[at]
		n.values[at] = value
		return replaced, true
	}
	if n.isLeaf() {
		n.keys = slices.Insert(n.keys, at, key)
		n.values = slices.Insert(n.values, at, value)
		return 0, false
	}
	replaced, found = n.children[at].insert(key, value)
	n.splitIfOverfull(at)
	return replaced, found
}

func (n *node) splitIfOverfull(at int) {
	child := n.children[at]
	if len(child.keys) <= maxKeys {
		return
	}
	n.keys = slices.Insert(n.keys, at, child.keys[degree])
	n.values = slices.Insert(n.values, at, child.values[degree])
	right := &node{keys: slices.Clone(child.keys[degree+1:]), values: slices.Clone(child.values[degree+1:])}
	child.keys = child.keys[:degree]
	child.values = child.values[:degree]
	if !child.isLeaf() {
		right.children = slices.Clone(child.children[degree+1:])
		child.children = slices.Delete(child.children, degree+1, len(child.children))
	}
	n.children = slices.Insert(n.children, at+1, right)
}

// remove returns the value removed. It may leave the node with one key too few.
func (n *node) remove(key int) (removed int, found bool) {
	at, isHere := slices.BinarySearch(n.keys, key)
	if n.isLeaf() {
		if !isHere {
			return 0, false
		}
		removed = n.values[at]
		n.keys = slices.Delete(n.keys, at, at+1)
		n.values = slices.Delete(n.values, at, at+1)
		return removed, true
	}
	if isHere {
		removed, found = n.values[at], true
		n.keys[at], n.values[at] = n.children[at].removeLast()
	} else {
		removed, found = n.children[at].remove(key)
	}
	n.topUp(at)
	return removed, found
}

func (n *node) removeLast() (key, value int) {
	if n.isLeaf() {
		return pop(&n.keys), pop(&n.values)
	}
	at := len(n.children) - 1
	key, value = n.children[at].removeLast()
	n.topUp(at)
	return key, value
}

func pop[T any](items *[]T) T {
	at := len(*items) - 1
	last := (*items)[at]
	*items = slices.Delete(*items, at, at+1)
	return last
}

func shift[T any](items *[]T) T {
	first := (*items)[0]
	*items = slices.Delete(*items, 0, 1)
	return first
}

// topUp gives the child at at a key from a sibling, or merges the two, if it has too few.
func (n *node) topUp(at int) {
	switch {
	case len(n.children[at].keys) >= minKeys:
	case at > 0 && len(n.children[at-1].keys) > minKeys:
		n.moveRight(at - 1)
	case at < len(n.keys) && len(n.children[at+1].keys) > minKeys:
		n.moveLeft(at)
	default:
		n.mergeAround(max(at-1, 0))
	}
}

// moveRight sends the last entry of the child left of key at up, and that key down to the right.
func (n *node) moveRight(at int) {
	left, right := n.children[at], n.children[at+1]
	right.keys = slices.Insert(right.keys, 0, n.keys[at])
	right.values = slices.Insert(right.values, 0, n.values[at])
	n.keys[at] = pop(&left.keys)
	n.values[at] = pop(&left.values)
	if !left.isLeaf() {
		right.children = slices.Insert(right.children, 0, pop(&left.children))
	}
}

// moveLeft sends the first entry of the child right of key at up, and that key down to the left.
func (n *node) moveLeft(at int) {
	left, right := n.children[at], n.children[at+1]
	left.keys = append(left.keys, n.keys[at])
	left.values = append(left.values, n.values[at])
	n.keys[at] = shift(&right.keys)
	n.values[at] = shift(&right.values)
	if !right.isLeaf() {
		left.children = append(left.children, shift(&right.children))
	}
}

func (n *node) mergeAround(at int) {
	left, right := n.children[at], n.children[at+1]
	left.keys = append(append(left.keys, n.keys[at]), right.keys...)
	left.values = append(append(left.values, n.values[at]), right.values...)
	left.children = append(left.children, right.children...)
	n.keys = slices.Delete(n.keys, at, at+1)
	n.values = slices.Delete(n.values, at, at+1)
	n.children = slices.Delete(n.children, at+1, at+2)
}

func (n *node) scan(from, to int, visit func(key, value int)) {
	for at, _ := slices.BinarySearch(n.keys, from); ; at++ {
		if !n.isLeaf() {
			n.children[at].scan(from, to, visit)
		}
		if at == len(n.keys) || n.keys[at] >= to {
			return
		}
		visit(n.keys[at], n.values[at])
	}
}

func (n *node) height() int {
	if n.isLeaf() {
		return 1
	}
	return 1 + n.children[0].height()
}

func (n *node) countNodes() int {
	count := 1
	for _, child := range n.children {
		count += child.countNodes()
	}
	return count
}

type btree struct{ root *node }

func (t *btree) get(key int) (value int, found bool) { return t.root.get(key) }

// insert returns the value replaced.
func (t *btree) insert(key, value int) (replaced int, found bool) {
	replaced, found = t.root.insert(key, value)
	if len(t.root.keys) > maxKeys {
		t.root = &node{children: []*node{t.root}}
		t.root.splitIfOverfull(0)
	}
	return replaced, found
}

// remove returns the value removed.
func (t *btree) remove(key int) (removed int, found bool) {
	removed, found = t.root.remove(key)
	if len(t.root.keys) == 0 && !t.root.isLeaf() {
		t.root = t.root.children[0]
	}
	return removed, found
}

// scan visits the entries with from <= key < to in ascending order.
func (t *btree) scan(from, to int, visit func(key, value int)) { t.root.scan(from, to, visit) }

func main() {
	lib.Run(func(i int) uint32 {
		rng := lib.NewRng(uint32(i))
		hash := lib.NewHash()
		tree := &btree{root: &node{}}
		inserts := 0
		add := func(value int, found bool) {
			if !found {
				value = -1
			}
			hash.AddInt(value)
		}

		for ; inserts < loads; inserts++ {
			add(tree.insert(rng.Below(keySpace), inserts))
		}

		for range churns {
			kind := rng.Below(4)
			key := rng.Below(keySpace)
			switch kind {
			case 0:
				add(tree.insert(key, inserts))
				inserts++
			case 1:
				add(tree.get(key))
			default:
				add(tree.remove(key))
			}
		}

		for range scans {
			from := rng.Below(keySpace)
			count, total := 0, 0
			tree.scan(from, from+1+rng.Below(scanWidth), func(_, value int) {
				count++
				total += value
			})
			hash.AddInt(count)
			hash.AddInt(total)
		}

		var keys []int
		tree.scan(0, keySpace, func(key, _ int) { keys = append(keys, key) })
		for n := 1; n < len(keys); n += 2 {
			add(tree.remove(keys[n]))
		}

		hash.AddInt(tree.root.height())
		hash.AddInt(tree.root.countNodes())
		tree.scan(0, keySpace, func(key, value int) {
			hash.AddInt(key)
			hash.AddInt(value)
		})
		return hash.Value()
	})
}
