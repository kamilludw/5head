internal sealed class Trie
{
    /// <summary>How many names <see cref="Suggest"/> gives.</summary>
    public const int Limit = 10;

    private readonly Node root;

    /// <param name="names">At least one.</param>
    public Trie(Name[] names)
    {
        root = new Node(names[0]);
        foreach (var name in names) Insert(name);
    }

    private void Insert(Name name)
    {
        var node = root;
        node.Offer(name);
        foreach (var letter in name.Text)
        {
            if (!node.Children.TryGetValue(letter, out var child))
            {
                child = new Node(name);
                node.Children.Add(letter, child);
            }
            node = child;
            node.Offer(name);
        }
        if (name.IsBetterThan(node.Name)) node.Name = name;
    }

    /// <summary>The best names that start with the prefix.</summary>
    public List<Name> Suggest(string prefix)
    {
        var names = new List<Name>();
        if (root.Walk(prefix) is not { } start) return names;
        var heap = new CandidateHeap();
        heap.Push(new Candidate(start.Best, start));
        while (heap.TryPop(out var candidate))
        {
            if (candidate.Node is not { } node)
            {
                names.Add(candidate.Best);
                if (names.Count == Limit) break;
                continue;
            }
            if (node.Name is { } name) heap.Push(new Candidate(name, null));
            foreach (var child in node.Children.Values) heap.Push(new Candidate(child.Best, child));
        }
        return names;
    }

    /// <summary>The names within one edit of the query, in no particular order.</summary>
    public List<Name> Lookup(string query)
    {
        var names = new List<Name>();
        var node = root;
        for (var at = 0; at < query.Length; at++)
        {
            var same = query.AsSpan(at);
            var rest = query.AsSpan(at + 1);
            Add(node.Walk(rest));
            foreach (var (letter, child) in node.Children)
            {
                Add(child.Walk(same));
                if (letter != query[at]) Add(child.Walk(rest));
            }
            if (!node.Children.TryGetValue(query[at], out var next)) return names;
            node = next;
        }
        Add(node);
        foreach (var child in node.Children.Values) Add(child);
        return names;

        void Add(Node? end)
        {
            if (end?.Name is { } name && !names.Contains(name)) names.Add(name);
        }
    }

    private sealed class Node(Name best)
    {
        public Dictionary<char, Node> Children { get; } = [];

        /// <summary>The name that ends here.</summary>
        public Name? Name { get; set; }

        /// <summary>The best name here or below.</summary>
        public Name Best { get; private set; } = best;

        public void Offer(Name name)
        {
            if (name.IsBetterThan(Best)) Best = name;
        }

        /// <summary>Follows the letters; null if that leads nowhere.</summary>
        public Node? Walk(ReadOnlySpan<char> letters)
        {
            var node = this;
            foreach (var letter in letters)
            {
                if (!node.Children.TryGetValue(letter, out var child)) return null;
                node = child;
            }
            return node;
        }
    }

    /// <summary>A name, or a node that stands for all names below it.</summary>
    private readonly record struct Candidate(Name Best, Node? Node);

    /// <summary>A binary heap with the best candidate on top.</summary>
    private sealed class CandidateHeap
    {
        private readonly List<Candidate> items = [];

        public void Push(Candidate item)
        {
            var i = items.Count;
            items.Add(item);
            while (i > 0)
            {
                var parent = (i - 1) / 2;
                if (items[parent].Best.IsBetterThan(item.Best)) break;
                items[i] = items[parent];
                i = parent;
            }
            items[i] = item;
        }

        public bool TryPop(out Candidate top)
        {
            if (items.Count == 0)
            {
                top = default;
                return false;
            }
            top = items[0];
            var last = items[^1];
            items.RemoveAt(items.Count - 1);
            if (items.Count > 0) SiftDown(last);
            return true;
        }

        /// <summary>Puts the item in the place of the top and lets it sink.</summary>
        private void SiftDown(Candidate item)
        {
            var i = 0;
            while (true)
            {
                var child = 2 * i + 1;
                if (child >= items.Count) break;
                if (child + 1 < items.Count && items[child + 1].Best.IsBetterThan(items[child].Best)) child++;
                if (item.Best.IsBetterThan(items[child].Best)) break;
                items[i] = items[child];
                i = child;
            }
            items[i] = item;
        }
    }
}
