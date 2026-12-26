using FiveHead;

const int Keys = 150_000;
const int Loads = 90_000;
const int Churns = 150_000;
const int Scans = 750;
const int ScanWidth = 2000;

Bench.Run(args, i =>
{
    var rng = new Rng((uint)i);
    var hash = new Hash();
    var tree = new BTree();

    for (var n = 0; n < Loads; n++) hash.AddInt(tree.Insert(rng.Below(Keys), n) ?? -1);

    var inserts = Loads;
    for (var n = 0; n < Churns; n++)
    {
        var kind = rng.Below(4);
        var key = rng.Below(Keys);
        var value = kind switch
        {
            0 => tree.Insert(key, inserts++),
            1 => tree.Get(key),
            _ => tree.Remove(key),
        };
        hash.AddInt(value ?? -1);
    }

    for (var n = 0; n < Scans; n++)
    {
        var from = rng.Below(Keys);
        var (count, total) = (0, 0L);
        tree.Scan(from, from + 1 + rng.Below(ScanWidth), (_, value) =>
        {
            count++;
            total += value;
        });
        hash.AddInt(count);
        hash.AddInt(total);
    }

    var keys = new List<int>();
    tree.Scan(0, Keys, (key, _) => keys.Add(key));
    for (var n = 1; n < keys.Count; n += 2) hash.AddInt(tree.Remove(keys[n]) ?? -1);

    hash.AddInt(tree.Height);
    hash.AddInt(tree.NodeCount);
    tree.Scan(0, Keys, (key, value) =>
    {
        hash.AddInt(key);
        hash.AddInt(value);
    });
    return hash.Value;
});

internal sealed class BTree
{
    private Node root = new([], [], []);

    public int Height => root.Height;

    public int NodeCount => root.CountNodes();

    public int? Get(int key) => root.Get(key);

    /// <summary>Returns the value replaced.</summary>
    public int? Insert(int key, int value)
    {
        var replaced = root.Insert(key, value);
        if (root.IsOverfull)
        {
            root = new Node([], [], [root]);
            root.SplitIfOverfull(0);
        }
        return replaced;
    }

    /// <summary>Returns the value removed.</summary>
    public int? Remove(int key)
    {
        var removed = root.Remove(key);
        root = root.WithoutEmptyTop();
        return removed;
    }

    /// <summary>Visits the entries with <c>from &lt;= key &lt; to</c> in ascending order.</summary>
    public void Scan(int from, int to, Action<int, int> visit) => root.Scan(from, to, visit);
}

/// <summary><c>children[k]</c> holds what lies between <c>keys[k - 1]</c> and <c>keys[k]</c>; a leaf has none.</summary>
internal sealed class Node(List<int> keys, List<int> values, List<Node> children)
{
    private const int Degree = 16;
    private const int MinKeys = Degree - 1;
    private const int MaxKeys = 2 * Degree - 1;

    private readonly List<int> keys = keys;
    private readonly List<int> values = values;
    private readonly List<Node> children = children;

    public bool IsOverfull => keys.Count > MaxKeys;

    public int Height => IsLeaf ? 1 : 1 + children[0].Height;

    private bool IsLeaf => children.Count == 0;

    public int CountNodes() => 1 + children.Sum(child => child.CountNodes());

    /// <summary>A root without keys gives way to its only child.</summary>
    public Node WithoutEmptyTop() => keys.Count == 0 && !IsLeaf ? children[0] : this;

    public int? Get(int key)
    {
        var at = keys.BinarySearch(key);
        if (at >= 0) return values[at];
        return IsLeaf ? null : children[~at].Get(key);
    }

    /// <summary>Returns the value replaced. May leave this node with one key too many.</summary>
    public int? Insert(int key, int value)
    {
        var at = keys.BinarySearch(key);
        if (at >= 0)
        {
            var replaced = values[at];
            values[at] = value;
            return replaced;
        }
        if (IsLeaf)
        {
            keys.Insert(~at, key);
            values.Insert(~at, value);
            return null;
        }
        var below = children[~at].Insert(key, value);
        SplitIfOverfull(~at);
        return below;
    }

    public void SplitIfOverfull(int at)
    {
        var child = children[at];
        if (!child.IsOverfull) return;
        var right = new Node(SplitOff(child.keys), SplitOff(child.values), child.IsLeaf ? [] : SplitOff(child.children));
        keys.Insert(at, TakeLast(child.keys));
        values.Insert(at, TakeLast(child.values));
        children.Insert(at + 1, right);
    }

    /// <summary>Returns the value removed. May leave this node with one key too few.</summary>
    public int? Remove(int key)
    {
        var at = keys.BinarySearch(key);
        if (IsLeaf)
        {
            if (at < 0) return null;
            keys.RemoveAt(at);
            return TakeAt(values, at);
        }
        int? removed;
        if (at >= 0)
        {
            removed = values[at];
            (keys[at], values[at]) = children[at].RemoveLast();
        }
        else
        {
            at = ~at;
            removed = children[at].Remove(key);
        }
        TopUp(at);
        return removed;
    }

    public void Scan(int from, int to, Action<int, int> visit)
    {
        var found = keys.BinarySearch(from);
        for (var at = found >= 0 ? found : ~found; ; at++)
        {
            if (!IsLeaf) children[at].Scan(from, to, visit);
            if (at == keys.Count || keys[at] >= to) return;
            visit(keys[at], values[at]);
        }
    }

    private (int Key, int Value) RemoveLast()
    {
        if (IsLeaf) return (TakeLast(keys), TakeLast(values));
        var last = children[^1].RemoveLast();
        TopUp(children.Count - 1);
        return last;
    }

    /// <summary>Gives a child with too few keys one from a sibling, or merges the two.</summary>
    private void TopUp(int at)
    {
        if (children[at].keys.Count >= MinKeys) return;
        if (at > 0 && children[at - 1].keys.Count > MinKeys) MoveRight(at - 1);
        else if (at < keys.Count && children[at + 1].keys.Count > MinKeys) MoveLeft(at);
        else MergeAround(Math.Max(at - 1, 0));
    }

    /// <summary>The last entry of the child left of the key goes up, and the key down to the right.</summary>
    private void MoveRight(int at)
    {
        var (left, right) = (children[at], children[at + 1]);
        right.keys.Insert(0, keys[at]);
        right.values.Insert(0, values[at]);
        keys[at] = TakeLast(left.keys);
        values[at] = TakeLast(left.values);
        if (!left.IsLeaf) right.children.Insert(0, TakeLast(left.children));
    }

    /// <summary>The first entry of the child right of the key goes up, and the key down to the left.</summary>
    private void MoveLeft(int at)
    {
        var (left, right) = (children[at], children[at + 1]);
        left.keys.Add(keys[at]);
        left.values.Add(values[at]);
        keys[at] = TakeAt(right.keys, 0);
        values[at] = TakeAt(right.values, 0);
        if (!right.IsLeaf) left.children.Add(TakeAt(right.children, 0));
    }

    private void MergeAround(int at)
    {
        var left = children[at];
        var right = TakeAt(children, at + 1);
        left.keys.Add(TakeAt(keys, at));
        left.keys.AddRange(right.keys);
        left.values.Add(TakeAt(values, at));
        left.values.AddRange(right.values);
        left.children.AddRange(right.children);
    }

    private static T TakeAt<T>(List<T> items, int at)
    {
        var item = items[at];
        items.RemoveAt(at);
        return item;
    }

    private static T TakeLast<T>(List<T> items) => TakeAt(items, items.Count - 1);

    /// <summary>What a split moves to the new node on the right.</summary>
    private static List<T> SplitOff<T>(List<T> items)
    {
        var tail = items[(Degree + 1)..];
        items.RemoveRange(Degree + 1, items.Count - Degree - 1);
        return tail;
    }
}
