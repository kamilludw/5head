# cons-rules

A targeting language: read rules as text, check them, bring them into a canonical form, and evaluate them over the pool by walking the tree.

- Pool: `makePool(6_000, 6)`. One iteration draws 120 rule texts from `Rng(i)` (`drawRule` with depth 3); one in 8 is then damaged (`damage`): cut short, given a stray character, or given a test that does not check out.
- **Language**, loosest first; `and`, `or`, `+`, `-` and `*` associate to the left.

  ```
  rule    = all { "or" all }
  all     = unary { "and" unary }
  unary   = "not" unary | test
  test    = "(" rule ")" | "true" | "false"
          | "between" "(" sum "," number "," number ")"      both ends included
          | "blocks" "(" number ")"                          the screen blocks this category
          | "tag" "has" string
          | text ( "==" | "!=" ) string
          | text [ "not" ] "in" "(" string { "," string } ")"
          | sum ( "<" | "<=" | ">" | ">=" | "==" | "!=" ) sum
  sum     = product { ( "+" | "-" ) product }
  product = factor { "*" factor }
  factor  = number | "floor" | "impressions" | "open" | "close" | "width" | "height"
  text    = "country" | "city" | "venue"
  number  = [ "-" ] digits                                   at most 1,000,000,000
  string  = '"' characters without '"' '"'
  ```

- **Errors** have a kind and a position: `unexpectedCharacter`, `unterminatedString`, `numberTooLarge`, `unexpectedToken`, `unknownField` (an unknown word where a field may stand), `unknownCategory` (not 0-23), `typeMismatch` (a text field or string where a number belongs, a number where a string belongs, or an ordering of texts). The whole text is lexed before it is parsed, so lexical errors come first.
- **Simplify**, bottom up:
  - fold arithmetic on numbers, and comparisons and `between` of nothing but numbers; put a lone number on the right of a comparison;
  - `between` with its ends the wrong way round is false;
  - sort the values of an `in` and drop repeated ones; with one value left it is `==`;
  - `!=` on texts and `not in` are parsed as `not` of the positive test; `not` of a constant, a `not` or a comparison is resolved;
  - `and` and `or` take over the parts of nested ones of their kind and drop their neutral constant; the other constant decides them; with one part left they are that part.
- Hash, per rule: the kind of the error (its place in the list above, from 0) and its position; or the simplified rule as text, the number of screens it matches and the sum of their ids.
