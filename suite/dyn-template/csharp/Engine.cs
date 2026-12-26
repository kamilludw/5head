using System.Globalization;
using System.Text;

internal abstract record Value
{
    public abstract bool IsTrue { get; }
    public virtual string Text => "";
    public virtual Value? Member(string name) => null;

    public static implicit operator Value(string text) => new TextValue(text);
    public static implicit operator Value(long n) => new IntValue(n);
    public static implicit operator Value(bool b) => new BoolValue(b);
}

internal sealed record TextValue(string Content) : Value
{
    public override bool IsTrue => Content != "";
    public override string Text => Content;
}

internal sealed record IntValue(long N) : Value
{
    public override bool IsTrue => N != 0;
    public override string Text => N.ToString(CultureInfo.InvariantCulture);
}

internal sealed record BoolValue(bool B) : Value
{
    public override bool IsTrue => B;
    public override string Text => B ? "true" : "false";
}

internal sealed record ListValue(Value[] Items) : Value
{
    public override bool IsTrue => Items.Length > 0;
}

internal sealed record ObjectValue(Dictionary<string, Value> Members) : Value
{
    public override bool IsTrue => true;
    public override Value? Member(string name) => Members.GetValueOrDefault(name);
}

internal abstract record Node;
internal sealed record TextNode(string Text) : Node;
internal sealed record OutputNode(string[] Path, Func<Value, Value>[] Filters) : Node;
internal sealed record EachNode(string[] Path, List<Node> Body) : Node;
internal sealed record IfNode(string[] Path, List<Node> Yes, List<Node> No) : Node;

internal sealed class Template
{
    private readonly List<Node> nodes;

    private Template(List<Node> nodes) => this.nodes = nodes;

    public static Template Parse(string source) => new(new Parser(source).All());

    /// <summary>Later scopes are inner ones: they hide the names of earlier ones.</summary>
    public string Render(params ReadOnlySpan<Value> scopes)
    {
        var renderer = new Renderer(scopes);
        renderer.Render(nodes);
        return renderer.ToString();
    }
}

internal sealed class Parser(string source)
{
    private int position;

    public List<Node> All()
    {
        var (nodes, end) = Block();
        return end == "" ? nodes : throw new FormatException($"unexpected {{{{{end}}}}}");
    }

    /// <summary>Reads up to an <c>else</c> or closing tag and returns that tag, or "" at the end of the source.</summary>
    private (List<Node> Nodes, string End) Block()
    {
        var nodes = new List<Node>();
        while (true)
        {
            var open = source.IndexOf("{{", position, StringComparison.Ordinal);
            var text = open == -1 ? source[position..] : source[position..open];
            if (text != "") nodes.Add(new TextNode(text));
            if (open == -1)
            {
                position = source.Length;
                return (nodes, "");
            }
            var close = source.IndexOf("}}", open, StringComparison.Ordinal);
            if (close == -1) throw new FormatException($"unclosed tag at {open}");
            position = close + 2;

            var tag = source[(open + 2)..close].Trim();
            if (tag == "else" || tag.StartsWith('/')) return (nodes, tag);
            if (tag.StartsWith("#each ", StringComparison.Ordinal)) nodes.Add(new EachNode(ParsePath(tag[6..]), BlockUntil("/each")));
            else if (tag.StartsWith("#if ", StringComparison.Ordinal)) nodes.Add(Conditional(ParsePath(tag[4..])));
            else nodes.Add(ParseOutput(tag));
        }
    }

    private List<Node> BlockUntil(string closing)
    {
        var (nodes, end) = Block();
        return end == closing ? nodes : throw new FormatException($"expected {{{{{closing}}}}}, found {{{{{end}}}}}");
    }

    private IfNode Conditional(string[] path)
    {
        var (yes, end) = Block();
        return end switch
        {
            "/if" => new IfNode(path, yes, []),
            "else" => new IfNode(path, yes, BlockUntil("/if")),
            _ => throw new FormatException($"expected {{{{/if}}}}, found {{{{{end}}}}}"),
        };
    }

    private static string[] ParsePath(string text)
    {
        var path = text.Trim().Split('.');
        return path.Contains("") || path[0].StartsWith('#') ? throw new FormatException($"bad path: {text}") : path;
    }

    private static OutputNode ParseOutput(string tag)
    {
        var parts = tag.Split('|');
        return new OutputNode(ParsePath(parts[0]), [.. parts.Skip(1).Select(Filters.Parse)]);
    }
}

internal sealed class Renderer(ReadOnlySpan<Value> scopes)
{
    private readonly StringBuilder html = new();
    private readonly List<Value> scopes = [.. scopes];

    public override string ToString() => html.ToString();

    public void Render(List<Node> nodes)
    {
        foreach (var node in nodes) Render(node);
    }

    private void Render(Node node)
    {
        switch (node)
        {
            case TextNode text:
                html.Append(text.Text);
                break;
            case OutputNode output:
                if (Lookup(output.Path) is not { } value) break;
                foreach (var filter in output.Filters) value = filter(value);
                AppendEscaped(value.Text);
                break;
            case EachNode each:
                if (Lookup(each.Path) is not ListValue list) break;
                foreach (var item in list.Items)
                {
                    scopes.Add(item);
                    Render(each.Body);
                    scopes.RemoveAt(scopes.Count - 1);
                }
                break;
            case IfNode conditional:
                Render(Lookup(conditional.Path) is { IsTrue: true } ? conditional.Yes : conditional.No);
                break;
        }
    }

    private Value? Lookup(string[] path)
    {
        var value = Resolve(path[0]);
        for (var i = 1; i < path.Length; i++) value = value?.Member(path[i]);
        return value;
    }

    private Value? Resolve(string name)
    {
        if (name == "this") return scopes[^1];
        for (var i = scopes.Count - 1; i >= 0; i--)
        {
            if (scopes[i].Member(name) is { } value) return value;
        }
        return null;
    }

    private void AppendEscaped(string text)
    {
        var copied = 0;
        for (var i = 0; i < text.Length; i++)
        {
            var entity = text[i] switch
            {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\'' => "&#39;",
                _ => null,
            };
            if (entity is null) continue;
            html.Append(text.AsSpan(copied..i)).Append(entity);
            copied = i + 1;
        }
        html.Append(text.AsSpan(copied..));
    }
}

internal static class Filters
{
    private static readonly string[] Weekdays = ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"];
    private static readonly string[] Months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

    public static Func<Value, Value> Parse(string text) => text.Trim().Split(':', 2) switch
    {
        ["upper"] => value => value.Text.ToUpperInvariant(),
        ["money", var currency] => OnInt(cents => FormatMoney(cents, currency)),
        ["pad", var digits] when int.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var width) => value => value.Text.PadLeft(width, '0'),
        ["date", "day"] => OnInt(FormatDay),
        ["date", "time"] => OnInt(FormatTime),
        ["date", "iso"] => OnInt(FormatIso),
        _ => throw new FormatException($"bad filter: {text}"),
    };

    private static Func<Value, Value> OnInt(Func<long, string> format) => value => value is IntValue(var n) ? format(n) : "";

    private static string FormatMoney(long cents, string currency)
    {
        var money = new StringBuilder(cents < 0 ? "-" : "");
        money.Append(currency switch
        {
            "EUR" => "€",
            "GBP" => "£",
            _ => $"{currency} ",
        });
        var amount = Math.Abs(cents);
        var digits = (amount / 100).ToString(CultureInfo.InvariantCulture);
        for (var i = 0; i < digits.Length; i++)
        {
            if (i > 0 && (digits.Length - i) % 3 == 0) money.Append(',');
            money.Append(digits[i]);
        }
        return money.Append(CultureInfo.InvariantCulture, $".{amount % 100:D2}").ToString();
    }

    private static string FormatTime(long epochSeconds)
    {
        var minutes = epochSeconds / 60;
        return string.Create(CultureInfo.InvariantCulture, $"{minutes / 60 % 24:D2}:{minutes % 60:D2}");
    }

    private static string FormatIso(long epochSeconds)
    {
        var (year, month, day) = CivilDate(epochSeconds / 86_400);
        return string.Create(CultureInfo.InvariantCulture, $"{year}-{month:D2}-{day:D2}");
    }

    private static string FormatDay(long epochSeconds)
    {
        var days = epochSeconds / 86_400;
        var (_, month, day) = CivilDate(days);
        return string.Create(CultureInfo.InvariantCulture, $"{Weekdays[days % 7]} {day} {Months[month - 1]}");
    }

    /// <summary>Days since 1970 to a Gregorian date, counting years from 1 March so that the leap day comes last.</summary>
    private static (long Year, long Month, long Day) CivilDate(long days)
    {
        var (era, dayOfEra) = Math.DivRem(days + 719_468, 146_097);
        var leapDays = dayOfEra / 1460 - dayOfEra / 36_524 + dayOfEra / 146_096;
        var yearOfEra = (dayOfEra - leapDays) / 365;
        var dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
        var m = (5 * dayOfYear + 2) / 153;
        var day = dayOfYear - (153 * m + 2) / 5 + 1;
        var year = era * 400 + yearOfEra;
        return m < 10 ? (year, m + 3, day) : (year + 1, m - 9, day);
    }
}
