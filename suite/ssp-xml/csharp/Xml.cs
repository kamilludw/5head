using System.Globalization;
using System.Text;

internal enum Fault
{
    Unterminated,
    Mismatch,
    Entity,
    Syntax,
    Value,
}

internal sealed class XmlFaultException(Fault fault, int position) : Exception($"{fault} at {position}")
{
    public Fault Fault { get; } = fault;
}

internal sealed record Tag(ReadOnlyMemory<char> Name, List<(ReadOnlyMemory<char> Name, ReadOnlyMemory<char> Value)> Attributes);

/// <summary>A pull parser.</summary>
internal sealed class XmlReader(string text)
{
    private enum TokenKind
    {
        Start,
        End,
        Text,
        Eof,
    }

    private readonly record struct Token(TokenKind Kind, Tag? Tag = null, ReadOnlyMemory<char> Text = default);

    private int position;

    /// <summary>The names of the open elements.</summary>
    private readonly Stack<ReadOnlyMemory<char>> open = new();

    /// <summary>The last tag closed itself: its end is still to come.</summary>
    private bool selfClosed;

    public XmlFaultException Fail(Fault fault) => new(fault, position);

    /// <summary>The next child of the open element, which the caller must read to its end; null at the end of the open one.</summary>
    public Tag? NextChild()
    {
        while (true)
        {
            var token = Next();
            if (token.Kind != TokenKind.Text) return token.Tag;
        }
    }

    /// <summary>The text of the open element, up to its end.</summary>
    public string ReadText()
    {
        var content = "";
        while (true)
        {
            var token = Next();
            switch (token.Kind)
            {
                case TokenKind.Start:
                    Skip();
                    break;
                case TokenKind.Text:
                    content = string.Concat(content, token.Text.Span);
                    break;
                default:
                    return content.Trim();
            }
        }
    }

    /// <summary>Passes over the rest of the open element.</summary>
    public void Skip()
    {
        while (NextChild() is not null) Skip();
    }

    public ReadOnlySpan<char> Attribute(Tag tag, string name)
    {
        foreach (var (key, value) in tag.Attributes)
        {
            if (key.Span.SequenceEqual(name)) return value.Span;
        }
        throw Fail(Fault.Value);
    }

    private Token Next()
    {
        if (selfClosed)
        {
            selfClosed = false;
            open.Pop();
            return new Token(TokenKind.End);
        }
        while (position < text.Length)
        {
            if (text[position] != '<') return new Token(TokenKind.Text, Text: ReadCharacters());
            if (TryEnclosed("<!--", "-->", out _) || TryEnclosed("<?", "?>", out _)) continue;
            if (TryEnclosed("<![CDATA[", "]]>", out var cdata)) return new Token(TokenKind.Text, Text: cdata);
            if (!TryEnclosed("</", ">", out var closed)) return new Token(TokenKind.Start, ReadTag());
            if (!open.TryPop(out var name) || !name.Span.SequenceEqual(closed.Span.TrimEnd())) throw Fail(Fault.Mismatch);
            return new Token(TokenKind.End);
        }
        return open.Count == 0 ? new Token(TokenKind.Eof) : throw Fail(Fault.Unterminated);
    }

    private ReadOnlyMemory<char> ReadCharacters()
    {
        var raw = text.AsMemory(position);
        var end = raw.Span.IndexOf('<');
        if (end >= 0) raw = raw[..end];
        position += raw.Length;
        return Unescape(raw);
    }

    private Tag ReadTag()
    {
        position++;
        var tag = new Tag(ReadName(), []);
        while (true)
        {
            while (position < text.Length && text[position] is ' ' or '\n' or '\t' or '\r') position++;
            if (Accept(">")) break;
            if (Accept("/>"))
            {
                selfClosed = true;
                break;
            }
            var name = ReadName();
            if (!Accept("=")) throw Fail(Fault.Syntax);
            if (!TryEnclosed("\"", "\"", out var value) && !TryEnclosed("'", "'", out value)) throw Fail(Fault.Syntax);
            tag.Attributes.Add((name, Unescape(value)));
        }
        open.Push(tag.Name);
        return tag;
    }

    private ReadOnlyMemory<char> ReadName()
    {
        var from = position;
        while (position < text.Length && IsNameCharacter(text[position])) position++;
        return position > from ? text.AsMemory(from, position - from) : throw Fail(Fault.Syntax);
    }

    private static bool IsNameCharacter(char c) => char.IsAsciiLetterOrDigit(c) || c is '-' or '.' or ':' or '_';

    private bool Accept(string mark)
    {
        var isNext = text.AsSpan(position).StartsWith(mark, StringComparison.Ordinal);
        if (isNext) position += mark.Length;
        return isNext;
    }

    /// <summary>If <paramref name="opening"/> is next, moves past the <paramref name="closing"/> after it and gives what is between them.</summary>
    private bool TryEnclosed(string opening, string closing, out ReadOnlyMemory<char> inner)
    {
        inner = default;
        if (!Accept(opening)) return false;
        var length = text.AsSpan(position).IndexOf(closing, StringComparison.Ordinal);
        if (length < 0) throw Fail(Fault.Unterminated);
        inner = text.AsMemory(position, length);
        position += length + closing.Length;
        return true;
    }

    private ReadOnlyMemory<char> Unescape(ReadOnlyMemory<char> raw)
    {
        var rest = raw.Span;
        var at = rest.IndexOf('&');
        if (at < 0) return raw;
        var unescaped = new StringBuilder(raw.Length);
        while (at >= 0)
        {
            unescaped.Append(rest[..at]);
            rest = rest[(at + 1)..];
            var end = rest.IndexOf(';');
            if (end < 0) throw Fail(Fault.Entity);
            unescaped.Append(CharacterOf(rest[..end]) ?? throw Fail(Fault.Entity));
            rest = rest[(end + 1)..];
            at = rest.IndexOf('&');
        }
        return unescaped.Append(rest).ToString().AsMemory();
    }

    /// <summary>What an entity, the part between &amp; and ;, stands for; null if it is unknown.</summary>
    private static string? CharacterOf(ReadOnlySpan<char> entity) => entity switch
    {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "apos" => "'",
        ['#', 'x', .. var digits] => CharacterOf(digits, NumberStyles.AllowHexSpecifier),
        ['#', .. var digits] => CharacterOf(digits, NumberStyles.None),
        _ => null,
    };

    private static string? CharacterOf(ReadOnlySpan<char> digits, NumberStyles style) =>
        int.TryParse(digits, style, CultureInfo.InvariantCulture, out var code) && code != 0 && Rune.TryCreate(code, out var rune)
            ? rune.ToString()
            : null;
}

/// <param name="Cdata">Write URLs as CDATA.</param>
/// <param name="References">Write characters beyond ASCII as references.</param>
internal readonly record struct Style(bool Cdata, bool References);

internal sealed class XmlWriter(Style style)
{
    private readonly StringBuilder text = new("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
    private readonly Stack<string> open = new();

    public override string ToString() => text.ToString();

    public void Start(string name, params ReadOnlySpan<(string Name, string Value)> attributes)
    {
        WriteTag(name, attributes);
        text.Append('\n');
        open.Push(name);
    }

    public void End()
    {
        var name = open.Pop();
        Indent();
        WriteEnd(name);
    }

    public void Element(string name, string content, params ReadOnlySpan<(string Name, string Value)> attributes)
    {
        WriteTag(name, attributes);
        Escape(content);
        WriteEnd(name);
    }

    public void Url(string name, string url, params ReadOnlySpan<(string Name, string Value)> attributes)
    {
        if (!style.Cdata)
        {
            Element(name, url, attributes);
            return;
        }
        WriteTag(name, attributes);
        text.Append("<![CDATA[").Append(url).Append("]]>");
        WriteEnd(name);
    }

    /// <summary>A line of markup as it stands.</summary>
    public void Raw(string markup)
    {
        Indent();
        text.Append(markup).Append('\n');
    }

    private void Indent()
    {
        for (var level = 0; level < open.Count; level++) text.Append("  ");
    }

    private void WriteTag(string name, ReadOnlySpan<(string Name, string Value)> attributes)
    {
        Indent();
        text.Append('<').Append(name);
        foreach (var (attribute, value) in attributes)
        {
            text.Append(' ').Append(attribute).Append("=\"");
            Escape(value);
            text.Append('"');
        }
        text.Append('>');
    }

    private void WriteEnd(string name) => text.Append("</").Append(name).Append(">\n");

    /// <summary>Copies the runs between the characters it replaces.</summary>
    private void Escape(string content)
    {
        var from = 0;
        var at = 0;
        foreach (var rune in content.EnumerateRunes())
        {
            var next = at + rune.Utf16SequenceLength;
            if (EscapeOf(rune) is { } replacement)
            {
                text.Append(content, from, at - from).Append(replacement);
                from = next;
            }
            at = next;
        }
        text.Append(content, from, content.Length - from);
    }

    private string? EscapeOf(Rune rune) => rune.Value switch
    {
        '&' => "&amp;",
        '<' => "&lt;",
        '>' => "&gt;",
        '"' => "&quot;",
        '\'' => "&apos;",
        < 128 => null,
        _ when !style.References => null,
        < 256 => $"&#{rune.Value};",
        _ => $"&#x{rune.Value:X};",
    };
}
