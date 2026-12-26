using System.Globalization;
using FiveHead;

const int RuleCount = 120;

var pool = Pool.Make(6_000, 6);

Bench.Run(args, i =>
{
    var hash = new Hash();
    var rng = new Rng((uint)i);
    for (var n = 0; n < RuleCount; n++)
    {
        var text = RuleText.Draw(rng, 3);
        if (rng.Below(8) == 0) text = RuleText.Damage(rng, text);
        Rule rule;
        try
        {
            rule = Parser.Parse(text).Simplify();
        }
        catch (RuleException error)
        {
            hash.AddInt((int)error.Kind);
            hash.AddInt(error.At);
            continue;
        }
        var count = 0;
        var idSum = 0;
        foreach (var screen in pool)
        {
            if (!rule.Matches(screen)) continue;
            count++;
            idSum += screen.Id;
        }
        hash.AddString(rule.ToString());
        hash.AddInt(count);
        hash.AddInt(idSum);
    }
    return hash.Value;
});

internal enum ErrorKind { UnexpectedCharacter, UnterminatedString, NumberTooLarge, UnexpectedToken, UnknownField, UnknownCategory, TypeMismatch }

internal sealed class RuleException(ErrorKind kind, int at) : Exception($"{kind} at {at}")
{
    public ErrorKind Kind => kind;
    public int At => at;
}

internal enum TextField { Country, City, Venue }

internal enum NumberField { Floor, Impressions, Open, Close, Width, Height }

internal enum Comparison { Less, AtMost, Greater, AtLeast, Equal, NotEqual }

internal static class Vocabulary
{
    public static readonly string[] Comparisons = ["<", "<=", ">", ">=", "==", "!="];

    public static TextField? ParseTextField(ReadOnlySpan<char> word) => word switch
    {
        "country" => TextField.Country,
        "city" => TextField.City,
        "venue" => TextField.Venue,
        _ => null,
    };

    public static NumberField? ParseNumberField(ReadOnlySpan<char> word) => word switch
    {
        "floor" => NumberField.Floor,
        "impressions" => NumberField.Impressions,
        "open" => NumberField.Open,
        "close" => NumberField.Close,
        "width" => NumberField.Width,
        "height" => NumberField.Height,
        _ => null,
    };

    public static Comparison? ParseComparison(ReadOnlySpan<char> symbol) => symbol switch
    {
        "<" => Comparison.Less,
        "<=" => Comparison.AtMost,
        ">" => Comparison.Greater,
        ">=" => Comparison.AtLeast,
        "==" => Comparison.Equal,
        "!=" => Comparison.NotEqual,
        _ => null,
    };

    public static string Name(this TextField field) => field switch
    {
        TextField.Country => "country",
        TextField.City => "city",
        _ => "venue",
    };

    public static string Name(this NumberField field) => field switch
    {
        NumberField.Floor => "floor",
        NumberField.Impressions => "impressions",
        NumberField.Open => "open",
        NumberField.Close => "close",
        NumberField.Width => "width",
        _ => "height",
    };

    public static string Read(this TextField field, Screen screen) => field switch
    {
        TextField.Country => screen.Country,
        TextField.City => screen.City,
        _ => screen.Venue,
    };

    public static long Read(this NumberField field, Screen screen) => field switch
    {
        NumberField.Floor => screen.FloorCents,
        NumberField.Impressions => screen.WeeklyImpressions,
        NumberField.Open => screen.OpenHour,
        NumberField.Close => screen.CloseHour,
        NumberField.Width => screen.Width,
        _ => screen.Height,
    };

    public static bool Holds(this Comparison op, long a, long b) => op switch
    {
        Comparison.Less => a < b,
        Comparison.AtMost => a <= b,
        Comparison.Greater => a > b,
        Comparison.AtLeast => a >= b,
        Comparison.Equal => a == b,
        _ => a != b,
    };

    public static Comparison Negated(this Comparison op) => op switch
    {
        Comparison.Less => Comparison.AtLeast,
        Comparison.AtMost => Comparison.Greater,
        Comparison.Greater => Comparison.AtMost,
        Comparison.AtLeast => Comparison.Less,
        Comparison.Equal => Comparison.NotEqual,
        _ => Comparison.Equal,
    };

    public static Comparison Mirrored(this Comparison op) => op switch
    {
        Comparison.Less => Comparison.Greater,
        Comparison.AtMost => Comparison.AtLeast,
        Comparison.Greater => Comparison.Less,
        Comparison.AtLeast => Comparison.AtMost,
        _ => op,
    };
}

/// <summary>A number computed from a screen.</summary>
internal abstract record Sum
{
    public abstract long Value(Screen screen);
    public virtual Sum Simplify() => this;
}

internal sealed record Number(long N) : Sum
{
    public override long Value(Screen screen) => N;
    public override string ToString() => N.ToString(CultureInfo.InvariantCulture);
}

internal sealed record Field(NumberField Name) : Sum
{
    public override long Value(Screen screen) => Name.Read(screen);
    public override string ToString() => Name.Name();
}

/// <param name="Op">One of + - *.</param>
internal sealed record Arithmetic(char Op, Sum Left, Sum Right) : Sum
{
    public override long Value(Screen screen) => Apply(Left.Value(screen), Right.Value(screen));

    public override Sum Simplify() => (Left.Simplify(), Right.Simplify()) switch
    {
        (Number a, Number b) => new Number(Apply(a.N, b.N)),
        var (left, right) => new Arithmetic(Op, left, right),
    };

    public override string ToString() => $"{Left} {Op} {Right}";

    private long Apply(long a, long b) => Op switch
    {
        '+' => a + b,
        '-' => a - b,
        _ => a * b,
    };
}

internal abstract record Rule
{
    public abstract bool Matches(Screen screen);
    public virtual Rule Simplify() => this;

    /// <summary>For an <see cref="AllOf"/> if <paramref name="neutral"/> is true, else for an <see cref="AnyOf"/>.</summary>
    protected static Rule SimplifyParts(List<Rule> parts, bool neutral)
    {
        var kept = new List<Rule>();
        foreach (var part in parts)
        {
            switch (part.Simplify())
            {
                case AllOf all when neutral:
                    kept.AddRange(all.Parts);
                    break;
                case AnyOf any when !neutral:
                    kept.AddRange(any.Parts);
                    break;
                case Constant constant when constant.Holds == neutral:
                    break;
                case Constant constant:
                    return constant;
                case var simple:
                    kept.Add(simple);
                    break;
            }
        }
        return kept switch
        {
            [] => new Constant(neutral),
            [var only] => only,
            _ => neutral ? new AllOf(kept) : new AnyOf(kept),
        };
    }
}

internal sealed record Constant(bool Holds) : Rule
{
    public override bool Matches(Screen screen) => Holds;
    public override string ToString() => Holds ? "true" : "false";
}

internal sealed record AllOf(List<Rule> Parts) : Rule
{
    public override bool Matches(Screen screen)
    {
        foreach (var part in Parts)
        {
            if (!part.Matches(screen)) return false;
        }
        return true;
    }

    public override Rule Simplify() => SimplifyParts(Parts, true);
    public override string ToString() => string.Join(" and ", Parts.Select(part => part is AnyOf ? $"({part})" : part.ToString()));
}

internal sealed record AnyOf(List<Rule> Parts) : Rule
{
    public override bool Matches(Screen screen)
    {
        foreach (var part in Parts)
        {
            if (part.Matches(screen)) return true;
        }
        return false;
    }

    public override Rule Simplify() => SimplifyParts(Parts, false);
    public override string ToString() => string.Join(" or ", Parts);
}

internal sealed record Not(Rule Part) : Rule
{
    public override bool Matches(Screen screen) => !Part.Matches(screen);

    public override Rule Simplify() => Part.Simplify() switch
    {
        Constant constant => new Constant(!constant.Holds),
        Not not => not.Part,
        Compare compare => compare with { Op = compare.Op.Negated() },
        var part => new Not(part),
    };

    public override string ToString() => Part is AllOf or AnyOf ? $"not ({Part})" : $"not {Part}";
}

internal sealed record Compare(Comparison Op, Sum Left, Sum Right) : Rule
{
    public override bool Matches(Screen screen) => Op.Holds(Left.Value(screen), Right.Value(screen));

    public override Rule Simplify() => (Left.Simplify(), Right.Simplify()) switch
    {
        (Number a, Number b) => new Constant(Op.Holds(a.N, b.N)),
        (Number a, var right) => new Compare(Op.Mirrored(), right, a),
        var (left, right) => new Compare(Op, left, right),
    };

    public override string ToString() => $"{Left} {Vocabulary.Comparisons[(int)Op]} {Right}";
}

internal sealed record Between(Sum Value, long Low, long High) : Rule
{
    public override bool Matches(Screen screen) => Includes(Value.Value(screen));

    public override Rule Simplify()
    {
        if (Low > High) return new Constant(false);
        return Value.Simplify() switch
        {
            Number number => new Constant(Includes(number.N)),
            var value => new Between(value, Low, High),
        };
    }

    public override string ToString() => string.Create(CultureInfo.InvariantCulture, $"between({Value}, {Low}, {High})");

    private bool Includes(long value) => Low <= value && value <= High;
}

internal sealed record Is(TextField Field, string Value) : Rule
{
    public override bool Matches(Screen screen) => Field.Read(screen) == Value;
    public override string ToString() => $"{Field.Name()} == \"{Value}\"";
}

internal sealed record OneOf(TextField Field, List<string> Values) : Rule
{
    public override bool Matches(Screen screen) => Values.Contains(Field.Read(screen));

    public override Rule Simplify()
    {
        var values = Values.Distinct().Order(StringComparer.Ordinal).ToList();
        return values is [var only] ? new Is(Field, only) : new OneOf(Field, values);
    }

    public override string ToString() => $"{Field.Name()} in (\"{string.Join("\", \"", Values)}\")";
}

internal sealed record HasTag(string Tag) : Rule
{
    public override bool Matches(Screen screen) => screen.Tags.Contains(Tag);
    public override string ToString() => $"tag has \"{Tag}\"";
}

internal sealed record Blocks(int Category) : Rule
{
    public override bool Matches(Screen screen) => (screen.BlockedCategories >> Category & 1) == 1;
    public override string ToString() => $"blocks({Category})";
}

internal enum TokenKind { Word, Symbol, Quoted, Digits, End }

/// <param name="Value">Of digits.</param>
internal readonly record struct Token(TokenKind Kind, int Start, int End, long Value = 0);

internal static class Lexer
{
    private const long MaxNumber = 1_000_000_000;

    /// <summary>Every token, and <see cref="TokenKind.End"/> at the end.</summary>
    public static List<Token> Lex(string text)
    {
        var tokens = new List<Token>();
        var at = 0;
        while (at < text.Length)
        {
            var start = at;
            switch (text[at++])
            {
                case ' ':
                    break;
                case >= 'a' and <= 'z':
                    while (at < text.Length && char.IsAsciiLetterLower(text[at])) at++;
                    tokens.Add(new Token(TokenKind.Word, start, at));
                    break;
                case >= '0' and <= '9' and var first:
                    long value = first - '0';
                    for (; at < text.Length && char.IsAsciiDigit(text[at]); at++)
                    {
                        value = value * 10 + (text[at] - '0');
                        if (value > MaxNumber) throw new RuleException(ErrorKind.NumberTooLarge, start);
                    }
                    tokens.Add(new Token(TokenKind.Digits, start, at, value));
                    break;
                case '"':
                    var end = text.IndexOf('"', at);
                    if (end == -1) throw new RuleException(ErrorKind.UnterminatedString, start);
                    at = end + 1;
                    tokens.Add(new Token(TokenKind.Quoted, start, at));
                    break;
                case '<' or '>' or '=' or '!':
                    if (at < text.Length && text[at] == '=') at++;
                    if (Vocabulary.ParseComparison(text.AsSpan(start..at)) is null) throw new RuleException(ErrorKind.UnexpectedCharacter, start);
                    tokens.Add(new Token(TokenKind.Symbol, start, at));
                    break;
                case '(' or ')' or ',' or '+' or '-' or '*':
                    tokens.Add(new Token(TokenKind.Symbol, start, at));
                    break;
                default:
                    throw new RuleException(ErrorKind.UnexpectedCharacter, start);
            }
        }
        tokens.Add(new Token(TokenKind.End, at, at));
        return tokens;
    }
}

internal sealed class Parser
{
    private readonly string text;
    private readonly List<Token> tokens;
    private int position;

    private Parser(string text)
    {
        this.text = text;
        tokens = Lexer.Lex(text);
    }

    private Token Next => tokens[position];
    private ReadOnlySpan<char> NextText => text.AsSpan(Next.Start..Next.End);

    public static Rule Parse(string text)
    {
        var parser = new Parser(text);
        var rule = parser.Any();
        return parser.Next.Kind == TokenKind.End ? rule : throw parser.Error(ErrorKind.UnexpectedToken);
    }

    private Rule Any()
    {
        var parts = new List<Rule> { All() };
        while (Accept("or")) parts.Add(All());
        return parts is [var only] ? only : new AnyOf(parts);
    }

    private Rule All()
    {
        var parts = new List<Rule> { Unary() };
        while (Accept("and")) parts.Add(Unary());
        return parts is [var only] ? only : new AllOf(parts);
    }

    private Rule Unary() => Accept("not") ? new Not(Unary()) : Test();

    private Rule Test()
    {
        if (Accept("("))
        {
            var rule = Any();
            Expect(")");
            return rule;
        }
        if (Accept("true")) return new Constant(true);
        if (Accept("false")) return new Constant(false);
        if (Accept("between")) return Between();
        if (Accept("blocks")) return Blocks();
        if (Accept("tag"))
        {
            Expect("has");
            return new HasTag(String());
        }
        if (Next.Kind == TokenKind.Word && Vocabulary.ParseTextField(NextText) is { } field)
        {
            position++;
            return TextTest(field);
        }
        var left = Sum();
        var op = Comparison();
        return new Compare(op, left, Sum());
    }

    private Between Between()
    {
        Expect("(");
        var value = Sum();
        Expect(",");
        var low = Number();
        Expect(",");
        var high = Number();
        Expect(")");
        return new Between(value, low, high);
    }

    private Blocks Blocks()
    {
        Expect("(");
        var unknown = Next.Start;
        var category = Number();
        if (category is < 0 or >= Pool.CategoryCount) throw new RuleException(ErrorKind.UnknownCategory, unknown);
        Expect(")");
        return new Blocks((int)category);
    }

    private Rule TextTest(TextField field)
    {
        if (Accept("==")) return new Is(field, String());
        if (Accept("!=")) return new Not(new Is(field, String()));
        if (Next.Kind == TokenKind.Symbol && Vocabulary.ParseComparison(NextText) is not null) throw Error(ErrorKind.TypeMismatch);
        var negated = Accept("not");
        Expect("in");
        Expect("(");
        var values = new List<string> { String() };
        while (Accept(",")) values.Add(String());
        Expect(")");
        var rule = new OneOf(field, values);
        return negated ? new Not(rule) : rule;
    }

    private Sum Sum()
    {
        var left = Product();
        while (true)
        {
            if (Accept("+")) left = new Arithmetic('+', left, Product());
            else if (Accept("-")) left = new Arithmetic('-', left, Product());
            else return left;
        }
    }

    private Sum Product()
    {
        var left = Factor();
        while (Accept("*")) left = new Arithmetic('*', left, Factor());
        return left;
    }

    private Sum Factor()
    {
        if (Next.Kind != TokenKind.Word) return new Number(Number());
        if (Vocabulary.ParseTextField(NextText) is not null) throw Error(ErrorKind.TypeMismatch);
        var field = Vocabulary.ParseNumberField(NextText) ?? throw Error(ErrorKind.UnknownField);
        position++;
        return new Field(field);
    }

    private Comparison Comparison()
    {
        var op = Next.Kind == TokenKind.Symbol ? Vocabulary.ParseComparison(NextText) : null;
        if (op is null) throw Error(ErrorKind.UnexpectedToken);
        position++;
        return op.Value;
    }

    private long Number()
    {
        var sign = Accept("-") ? -1 : 1;
        return Next.Kind switch
        {
            TokenKind.Digits => sign * tokens[position++].Value,
            TokenKind.Quoted => throw Error(ErrorKind.TypeMismatch),
            _ => throw Error(ErrorKind.UnexpectedToken),
        };
    }

    private string String()
    {
        switch (Next.Kind)
        {
            case TokenKind.Quoted:
                var (_, start, end, _) = tokens[position++];
                return text[(start + 1)..(end - 1)];
            case TokenKind.Digits:
                throw Error(ErrorKind.TypeMismatch);
            default:
                throw Error(ErrorKind.UnexpectedToken);
        }
    }

    /// <summary>Moves past the word or symbol if it is next.</summary>
    private bool Accept(string expected)
    {
        var isNext = Next.Kind is TokenKind.Word or TokenKind.Symbol && NextText.SequenceEqual(expected);
        if (isNext) position++;
        return isNext;
    }

    private void Expect(string expected)
    {
        if (!Accept(expected)) throw Error(ErrorKind.UnexpectedToken);
    }

    /// <summary>An error at the next token.</summary>
    private RuleException Error(ErrorKind kind) => new(kind, Next.Start);
}

internal static class RuleText
{
    private static readonly string[] InvalidTests = ["floor == \"GB\"", "country < 5", "venue == 5", "country * 2 > 5", "blocks(24)", "floor < 1000000001"];

    /// <summary>Parts go without brackets half of the time, which leaves their grouping to precedence.</summary>
    public static string Draw(Rng rng, int depth)
    {
        if (depth == 0 || rng.Below(5) == 0) return DrawTest(rng);
        var kind = rng.Below(5);
        if (kind == 0) return $"not {DrawPart(rng, depth)}";
        var parts = new string[2 + rng.Below(3)];
        for (var k = 0; k < parts.Length; k++) parts[k] = DrawPart(rng, depth);
        return string.Join(kind <= 2 ? " and " : " or ", parts);
    }

    public static string Damage(Rng rng, string text)
    {
        var kind = rng.Below(3);
        var at = rng.Below(text.Length);
        return kind switch
        {
            0 => text[..at],
            1 => $"{text[..at]}{"\"(),<$&x9"[rng.Below(9)]}{text[at..]}",
            _ => $"{text} and {InvalidTests[rng.Below(InvalidTests.Length)]}",
        };
    }

    private static string DrawPart(Rng rng, int depth)
    {
        var part = Draw(rng, depth - 1);
        return rng.Below(2) == 0 ? $"({part})" : part;
    }

    private static string DrawTest(Rng rng)
    {
        var op = Vocabulary.Comparisons[rng.Below(6)];
        switch (rng.Below(12))
        {
            case 0: return $"country in ({DrawList(rng, Pool.Countries)})";
            case 1: return $"country not in ({DrawList(rng, Pool.Countries)})";
            case 2: return $"venue in ({DrawList(rng, Pool.Venues)})";
            case 3: return $"venue {(rng.Below(2) == 0 ? "==" : "!=")} \"{Pool.Venues[rng.Below(16)]}\"";
            case 4: return $"tag has \"{Pool.Tags[rng.Below(32)]}\"";
            case 5: return $"floor {op} {50 + rng.Below(1950)}";
            case 6: return $"{rng.Below(200_000)} {op} impressions";
            case 7:
                var low = rng.Below(9);
                return string.Create(CultureInfo.InvariantCulture, $"between(open, {low}, {low - 1 + rng.Below(6)})");
            case 8: return $"blocks({rng.Below(24)})";
            case 9: return $"width * height {op} {1 + rng.Below(8)} * 1000000";
            case 10: return $"close - open {op} {10 + rng.Below(8)} + {rng.Below(5)}";
            default: return rng.Below(2) == 0 ? "true" : $"{rng.Below(9)} * 2 {op} {rng.Below(9)} - {rng.Below(9)}";
        }
    }

    private static string DrawList(Rng rng, string[] from)
    {
        var items = new string[1 + rng.Below(5)];
        for (var k = 0; k < items.Length; k++) items[k] = $"\"{from[rng.Below(from.Length)]}\"";
        return string.Join(", ", items);
    }
}
