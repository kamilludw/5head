# npm-acorn

What a small minifier does: `acorn` parses modules, `acorn-walk` visits their trees to count and to rename, `astring` prints them. TypeScript only.

- Setup: 120 modules from `Rng(1)`, about 20 KB each. A module has an import, a constant, eight functions and two classes. Functions have default and destructured parameters and contain, nested in each other, constants, destructuring, object literals with shorthands and methods, `map` and `reduce` with arrow functions, loops, `if`, `switch`, `try`, template literals and inner functions. Parameters and loop variables may hide an outer name. The modules are valid and run without errors.
- One iteration draws 10 modules from `Rng(i)`. For each it
  1. parses the source as an ES module;
  2. counts the nodes of each type (`full`) and the calls by name of function or method (`simple`);
  3. finds the scope of every declaration, resolves every identifier to the innermost scope that declares it (`fullAncestor`, twice), and gives all parameters and local variables short names: `a`, `b`, ... `z`, `aa`, in the order in which the walk meets them, counted anew for each statement of the module, without reserved words and names that the module uses from outside or declares at its top. Names at the top level stay. A shorthand `{ total }` becomes `{ total: a }`;
  4. prints the tree.
- Hash: per module how many names were changed, and the number of bytes of the output in UTF-8; when `i % 8 == 7`, every byte and then their number. Then both tables of counts, by name.

Where the work goes: many small objects and property reads. The three packages dispatch on the type of a node through tables of functions, so call sites see many targets. None of them generates code.

## Bun's own library

`Bun.Transpiler` with `minify: { identifiers: true }` in place of all three packages: one call parses a module, gives short names and prints it. The option is missing from the types and the documentation of the transpiler. Dead code is left in, as in the original.

Which names are short differs: imports, constants of the module that are not exported and private fields get one too, and the most frequent variables get theirs first. Exports keep their names, and the modules compute the same values.

**This version does less.** Bun hands out no syntax tree, and `scan` lists only imports and exports, so there are no counts of nodes, calls and renamed variables. The hash has only the output, by the same rule as above.
