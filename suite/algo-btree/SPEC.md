# algo-btree

An ordered map as a B-tree of minimum degree 16: load it, churn it, scan ranges, thin it out.

- **Tree.** Keys and values are integers. Every node has at most 31 keys, and every node but the root at least 15. A node holds its keys and values in two growable arrays, and the children in a third, which is empty in a leaf. Within a node keys are found by binary search. Haskell's nodes are immutable, as its maps are: a change makes new nodes from the leaf up to the root and shares all others. Java has no growable array of integers, so it brings a small one, `IntList`. Arnie's types can't contain themselves, so its nodes are in one list and know their children by place.
- **Insert** goes down to a leaf, or replaces the value where the key turns up, and returns the value that was there. On the way back up, a child that now has 32 keys is split: the first 16 stay, the next moves up into the parent, the last 15 go to a new node on its right. If the root overflows, a new root goes on top first.
- **Remove** returns the value it took out. A key in a leaf is just taken out; in an inner node the greatest entry of the child to its left takes its place. On the way back up, a child that now has 14 keys is topped up:
  1. from its left sibling, if that has more than 15 keys: the parent's key comes down, the sibling's last key goes up, its last child moves over;
  2. otherwise the same way from its right sibling;
  3. otherwise it is merged with its left sibling, or with the right one if it is the first child, around the parent's key between them.

  A root without keys gives way to its only child.
- **Scan** visits the entries with `from <= key < to` in ascending order: recursion with a callback.
- One iteration, from `Rng(i)`, starts with an empty tree. The value of an insert is the number of inserts before it.
  1. Load: 90,000 inserts with key `below(150_000)`.
  2. Churn: 150,000 times draw `kind = below(4)`, then a key `below(150_000)`. 0 inserts, 1 gets, 2 and 3 remove.
  3. 750 scans: `from = below(150_000)`, `to = from + 1 + below(2000)`.
  4. Thin out: list all keys with a scan, and remove the second, the fourth and so on.
- Hash: for each insert, get and remove the value returned, or -1 for none; per scan the number of entries and the sum of their values; at the end the height (1 for a lone leaf), the number of nodes, and every key and value.
