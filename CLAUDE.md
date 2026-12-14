# CLAUDE.md — vcl

Conventions, HTDP design style, and the conformance ratchet table live in the main `fhir` repo's
CLAUDE.md (`~/Projects/fhir`); this file holds only the notes for this package. This repo root IS the
`vcl` collection (`(define collection "vcl")`): modules are `vcl/compile` etc., and imports of the
foundation use collection paths (`fhir/model/node`, never a relative path into another package).
The CLI is `cli.rkt` (`raco vcl`); the conformance runner(s) live in `tests/` behind `--tck`.

## VCL lang (`#lang vcl`, `vcl/`)
VCL — the ValueSet Compose Language (build.fhir.org/ig/FHIR/ig-guidance/vcl.html), a compact
URL-embeddable syntax for ValueSet composes — as the 5th brag lang. `vcl/parser/vcl.g4` is the
official ANTLR grammar vendored verbatim; `grammar.rkt` ports it rule-for-rule (documented
deviations: a named `tail` rule; codeList accepts a singleton so decompiled one-code `in` filters
round-trip). The lexer is faithful to the g4's deliberate URI greed (a URI token eats `;&^{}`
until whitespace/paren — hence the bracketed `(system)` form). Prefab AST + `lower`
(`parser/ast.rkt`), memoized `parse-vcl -> Result` (the cql pattern). `vcl/compile.rkt` maps AST →
ValueSet.compose: disjunction → include entries, conjunction → one include's AND'd filters,
top-level `-` → exclude, `(system)` distributes (codes collapse into one concept list), `^uri` →
valueSet, the 11 filter ops + R6 `of`; NOT compose-expressible (nested exclusion, conjoined
enumerations, bare `*`) errs clearly. `vcl-print` re-brackets compound members (the spec has NO
`,`/`;` precedence). `vcl/decompile.rkt` is the reverse (compose→VCL; nested filter values
reparse via the real grammar). Conformance: all **60 spec examples** (vendored,
`vcl/tests/vendor/`) parse AND survive the print∘parse fixpoint; compose round-trip law tested.
`#lang vcl` (one expression per file; parse errors are COMPILE errors) provides
source/expression/compose/valueset; `raco vcl <expr>` prints the ValueSet. **Implicit VCL
ValueSets work in `$expand`**: `terminology/service.rkt` recognizes `http://fhir.org/VCL?v1=…`,
percent-decodes (spec SHALL), compiles, and expands against its index — so `%terminologies` and
the validator see VCL urls as real ValueSets.

**Editor and agent support** (`support.rkt`, through `fhir/lang/support`): a document's diagnostics
(the one expression compiled to a compose); the language server loads it by collection name.

**Workspace support** (`workspace.rkt`): each `.vcl` file is the ValueSet `<canonical>/ValueSet/<stem>`
(name from the stem); `run` expands it by `$expand` (fhir-tx, dynamic-required — it depends on vcl),
else lists the enumerated codes and says so; `explain` of `system|code` evaluates each include and
exclude of the compose alone (printed back as VCL) and says which hold the code.

**Documentation for users and agents** (2026-11-09; the family's pattern, see the main repo's
CLAUDE.md). `guide.md` is the language for agents — cheat sheet, the operator table, a worked
example, what a compose cannot say, running it, common problems — provided by `vcl/workspace` as
`guide` (fhir-mcp's `learn://vcl`); `tests/guide-test.rkt` compiles every ```vcl block and checks
its claims (the operator table against the compiler, the worked example's compose and url, the
refusals, the command line on a `#lang vcl` file). `.claude/skills/vcl/SKILL.md` is the workflow
without MCP (every command in it was run). `scribblings/vcl.scrbl` is the manual;
`tests/docs-test.rkt` renders it and fails on a broken reference to its own sections or `vcl/…`
bindings. Writing them found and fixed: `raco vcl <file>` rejected EVERY file with a `#lang vcl`
line (blanking the line kept a newline, which VCL's lexer forbids; the line is now removed and a
diagnostic moved back to the file's line), and a `#lang vcl` module's parse error was positioned in
the bare expression (`<input>:1:28`), not the file (the reader now gives the string its srcloc and
the macro raises at the exact character). Also found then, and fixed in fhir-tx: `$expand`'s and
`$validate-code`'s `url` input did not compile an unregistered VCL url (the operations' resolver now
falls back to the implicit VCL ValueSet, as `raco fhir-tx expand` and `%terminologies` did).

**A file that is not there; terms with no system** (2026-11-13). Found writing the manual, each
with a test that fails without the fix (`tests/cli-test.rkt`, compile.rkt's and cli.rkt's tests):
- `raco vcl nothere.vcl` compiled the file NAME as an expression (the code `nothere`, its property
  `vcl`), exit 0. An argument that can only be a file (`file-like?` in cli.rkt: it ends in `.vcl` or
  has a `/`, and has none of the characters an expression with either needs — brackets, `^`, quotes,
  operators) is opened as one: with no file, the family's `vcl: cannot read <path>`, exit 2.
  `(http://example.org/cs)panadol.vcl` and `^http://…/ValueSet/x` are still expressions.
- `a;b` compiled to includes with no `system`. The grammar makes the `(system)` prefix optional and
  the specification's examples use it (`A;B`, `concept<<B`, `(10007-3;10008-1)` — the 60 still parse
  and round-trip; nothing in the parser changed but positions), but a compose include that lists
  concepts or filters SHALL name their system (FHIR's vsd-1, vsd-2: the family's validator refused
  the ValueSet `raco vcl` printed). So the COMPILE step refuses a code or a filter that reaches its
  include with no system (`with-system`: `a code requires a (system) prefix to be
  compose-expressible: a`); `^valueset` needs none.
- **Refusals are positioned.** The parser keeps where each simple term stood (parse.rkt
  `syntax->datum/locs` over brag's syntax, `lower`'s `loc-of`, `attach-loc!` on the term — fml's
  pattern); compile.rkt raises a Refusal with the term (`refuse`), and the error carries a `compile`
  diagnostic (`attached-diagnostic`) at the term, or at the first term of a group (`term-loc`), with
  the message alone (the command line printed `VCL: invalid encoding "vcl: …" (see …)`). All four
  older refusals go the same way; `validation-error-message` is unchanged. An AST built by hand has
  no place.
- `#lang vcl` compiles the expression to its compose when the module is BUILT (base.rkt's
  `vcl-source` checks `vcl->compose`, not only the parse): a refusal is a syntax error at the term
  (`a;b`, `*` were a run-time error with a stack trace). workspace.rkt gives a problem that names no
  file its file (`in-file`: a parse error had none, so the hub could not list it under the file).

**A workspace problem at its own line** (2026-11-13): `workspace.rkt` cut the `#lang vcl` line off
before compiling and reported a problem at the expression's line 1 — one line early in the file.
`in-text` moves it by what stood before the expression (`prefix`: the `#lang` line, blank lines,
indentation), as the command line already did.


**Quality, performance and specification pass** (2026-11-13). The specification page's source
(FHIR/ig-guidance `input/pagecontent/vcl.md`; build.fhir.org itself was not reachable) was read
again: the grammar and the 60 examples are byte-identical to the vendored ones (SOURCE.txt files
say so). Held to a dump of everything the package gives over the 60 examples and ~90 probes
(AST, print and reparse, compose, decompile and the law, ValueSet, editor and workspace
diagnostics): every difference is one named below. Tests 238 -> 338.
- **Parsing is linear** (`parser/descent.rkt`, `descend`). brag's parser is quadratic in a flat
  list: 800 enumerated codes took 1.4 s, 4,000 about half a minute (a bench of several thousand
  never finished). The grammar is LL(3), so it is read directly, rule by rule, producing brag's own
  tree and the `simpleExpr` places `lower` reads; it only ever ACCEPTS — on any token it does not
  expect it answers #f and `parse.rkt` hands the tokens to brag (`brag-parse`), whose error is the
  diagnostic, so every message is brag's as before. 800 codes 2 ms, 8,000 23 ms; compile, print
  and decompile were already linear (8,000: 2-3 ms each). `tests/descent-test.rkt`: the two
  parsers agree, tree and places, on the 60 examples and 1,500 generated expressions (1,183
  accepted by both, 317 refused by both; it fails on a planted off-by-one). The memo is bounded
  (`cache-limit`, emptied at 4,096 texts: the terminology service compiles every implicit url).
- **The lexer** (`lexer.rkt`, now `tokenize : string -> (listof Token)`, positions from `lexer`'s
  own start/end, no srcloc wrapping, no WS tokens): letters and digits are ASCII's, as the g4 writes
  them (BEHAVIOUR: `café` unquoted and `http://ä.org` were accepted; the spec: codes with other
  characters are quoted, URIs percent-encoded); the g4's `+-.` inside the URI set is read as three
  characters, not ANTLR's range that holds the comma (unchanged behaviour, now said). A lex error
  quotes the text from the character that failed (it quoted what FOLLOWED it, `` `` `` for `@`),
  and says the three mistakes it can tell: a line break (`a line break is not permitted in a VCL
  expression`), a quoted value that does not end or holds another escape, an unquoted non-ASCII
  letter. An empty text is `the expression is empty` (brag's `unexpected no-tokens `#f``), as
  fhirpath says it.
- **The printer is its own module** (`print.rkt`, `vcl-print`, still provided by compile.rkt too),
  with ONE operator table (`filter-operators` in ast.rkt, `operator-lexeme`; ast.rkt had two,
  compile.rkt a third) and one bracketing function (`member-text`: `group` and `print-member` were
  the same). BEHAVIOUR (each broke print∘parse or the decompile law): a URI that something follows
  is printed with a space after it (`followed`, `ends-in-uri?`: `^vs ;…`, `{p^uri }`, `uri .p`; it
  was read back as one long URI, or not at all); a value set with a version as `^(uri|v)` (the
  version tail takes any character but a bracket); a URI-looking value after an operator other than
  `^`/`~^` is quoted (a decompiled `p=http://x/y` did not parse).
- **Compile** (compile.rkt): BEHAVIOUR — an `exists` value other than true/false is refused at the
  term (the g4's comment, FHIR's filter.value); a code holding a comma in a `^{…}` list is refused
  (the compose's value is one comma-separated list); value sets in a conjunction are one include's
  `valueSet` list, with its filters (`conj->include`: R5 on, an include's value sets intersect;
  they were refused as "non-filter terms"); the implicit url (`implicit-url`, now provided)
  percent-encodes `%`, whitespace, `#`, `&`, `+` and non-ASCII so that decoding gives the
  expression back (the spec: a reader SHALL percent-decode; `(http://x/a%28b%29)c` came back as
  `(http://x/a(b))c`, which does not lex) and leaves the rest as the spec's own example writes it.
- **Decompile** (decompile.rkt): BEHAVIOUR — an include's value sets are a conjunction, with its
  filters (`valueSet: [a, b]` printed `^a;^b`, which recompiled to ONE value set
  `http://a;^http://b`; filters dropped the value sets); a compose with no include and a nested
  list that is not VCL are said (`cdr`/`ok-value` contract violations).
- **One reading of a `.vcl` file's text** (`text.rkt`: `file-expression`, `in-file-text`,
  `with-file`) for cli.rkt (`shift`, its own head stripping, `with-source`), workspace.rkt
  (`prefix`, `in-text`, `in-file`) and support.rkt (`blank-lang-line` + trim). BEHAVIOUR: the
  editor put a problem in a `#lang vcl` file a line or more early (always line 1); `raco vcl`
  refused a blank line after `#lang vcl` (a lex error at it). workspace.rkt lost a module-level
  redefinition of an imported `exn:fail:diagnostic-diagnostic` through `dynamic-require`.
- Decided against / left: a conjunction around a disjunction (`p=x,(q=y;r=z)`) is refused though
  it distributes into includes (DNF; the text would not round-trip and can grow exponentially);
  `^vs,^vs` is read with R5's intersection (R4 said union); `(s)(a;b),^vs` (codes AND a value set,
  which a compose can hold) stays refused; a versioned URI as a `^` value can only end its list
  (the grammar has no bracketed form there); `of` and nested filter lists are not in FHIR R6
  ballot4's filter-operator codes (the manual's Limits say so).

**`run` asks `$expand` of its own module** (2026-11-28): workspace.rkt's `expand` looked the
operation up by its code, which loads every package's operations first (the mapping language's
grammar among them: most of the 0.7 s a process's first expansion took). It takes
`fhir/terminology/operations`' `$expand` value itself.

**A built module holds its value set; the grammar loads when a text needs it** (2026-11-29; the
main repo's CLAUDE.md, "Modules that keep what their build computed", second part). A `#lang vcl`
module was checked when built (the `vcl-source` macro compiled the expression and threw the
result away) and parsed and compiled twice more whenever it was loaded. The READER
(lang/reader.rkt) now parses and compiles, raising the syntax error at the character or the term
(`refuse!`), and emits `(vcl-module-form text expression compose valueset)`; base.rkt quotes the
four and requires neither the parser nor the compiler at any phase (a `for-syntax` require still
declares a module in every process that loads the built one). `vcl-source` is gone. And
parser/parse.rkt loads brag's parser of the grammar (`lazy-require`) only for a text descent does
not accept: its tables were 44 ms of every process that loads the terminology service, which
compiles implicit VCL urls. `tests/module-test.rkt` builds a module (no test had: a slip in the
module language's template passed the whole suite), checks it loads with neither parser nor
compiler, that what it provides is what the functions give for the text, and that an expression a
compose cannot hold, or one that does not parse, fails the build at its place. Measured, whole
process, one machine back to back: a program that requires one `.vcl` module 216 -> 181 ms
(Racket alone 87). Tests 338 -> 349.

**The shared rule** (2026-11-29): base.rkt's reader form is `fhir/lang/kept`'s
`define-reader-form`, and `tests/module-test.rkt` builds and inspects its module with that
module's `testing` helpers (the main repo's CLAUDE.md, "Third part"). No behaviour changed.

**The parser that runs is written by hand; the brag grammar publishes what it reads** (2026-12-07;
the owner, of sql-on-fhir and then of every language: "I want the actual parse to be based on the
hand written one for performance. Antlr and brag are means as ways to publish the grammar and
should be shown as equivalent to the faster parser"). descent.rkt only ACCEPTED, and every text
with a mistake in it was handed to brag for its error. Now `descend` answers the tree or a
`(refused at)` — the index of the first token no expression could hold where it stands, the number
of tokens when the expression ends too soon — and parse.rkt's `refusal` makes the diagnostic from
that token with the foundation's `refusal-diagnostic` (the words `exn->diagnostic` made of brag's
error: `unexpected comma `,``, `the expression ends after `<<``). The reader took a token or
refused it everywhere but one place: a code that begins a filter in a `{…}` list with no operator
after it is refused at the token AFTER the code (`(refuse 1)`: the code could stand).
parse.rkt no longer requires grammar.rkt, lazily or otherwise; its `grammar-tree` submodule (for
the test) is the only place that does.
- **Held** (`tests/descent-test.rkt`): the parser brag builds from grammar.rkt gives the same tree
  and the same place for every term, or refuses at the same token — the 60 examples, 1,500
  generated expressions (1,183 read, 317 refused) and EVERY sequence of up to four tokens of the
  23 kinds (292,561 texts, 103 of them expressions; the test takes 37 s). And in a fresh namespace,
  parsing right and wrong expressions leaves grammar.rkt undeclared.
- **How brag is asked where it refuses** (`brag-refused-at`, the submodule): brag names the LAST
  token both when that token cannot stand and when more is needed after it. The old probe (a copy
  of the last token appended: did the error move?) was a guess, and wrong for `( ( a )`: with a
  `)` appended that is a whole expression, so it said `unexpected close `)``. The exact question:
  more is needed when SOME token (one of each kind is tried) put after the last moves the error
  past it or makes a sentence. The parser needs no probe; it now says `the expression ends after
  `)`` there — the one message that changed, apart from a token's value being printed as it is
  (brag's error wrote a `"` or `\` in it with Racket's escapes).
- **Measured** (one machine, three runs): 2,000 short texts, nearly all refused: 210-360 ms -> 42-52
  ms; a process's first refused text 29-47 ms (loading brag's tables) -> under 1 ms. Texts that
  were read are read as before (descent was already what read them).
Tests 349 -> 356.

**The specification's grammar given to ANTLR; the tokenizer written by hand** (2026-12-07, later).
Until now the brag port was equal to the official `vcl.g4` by reading, and the tokens were cut by
a br-parser-tools lexer. Two jobs, each ending in a test.
- **ANTLR is asked of the vendored file** (`tests/antlr-test.rkt`, `tests/antlr/Check.java`, a
  bridge that only runs ANTLR's generated lexer and parser and prints; run where `VCL_ANTLR`
  names antlr-4.13.2-complete.jar and java/javac are there — the docs workflow fetches the jar
  from Maven Central pinned by SHA-256 — and skipped with a note otherwise). Nothing is added to
  the g4: its first rule ends with EOF, and it is copied to a temporary directory as `VCL.g4`,
  the name its `grammar VCL;` line asks for. ANTLR 4.13.2 reads it with no warning. Over
  1,985,890 texts (`tests/grammar-corpus.rkt`, which descent-test.rkt and lexer-test.rkt share:
  the 60 examples; the 1,098 texts the printer and the decompiler write for the examples and the
  generated expressions; the 1,500 generated; 10,065 examples with one token removed, doubled,
  swapped or replaced; 337 with a comma written against a URI; every sequence of up to four
  tokens; every string of up to four of 32 characters, one of each kind the token rules tell
  apart; every string of up to six of the nine a URI turns on), 70 s:
  - TOKENS (ANTLR's lexer against `tokenize`, by character offsets, up to the first text no rule
    takes, and where that is): the same on 1,982,034. The 3,856 others are ONE class, `comma`.
  - PARSERS, on the 489,938 texts that are tokens throughout (the parser in use is given
    ANTLR's tokens where the two cut otherwise, so the parsers are compared on every one): both
    read 6,527, the rules nested the same way around the same tokens (`tail` spliced out);
    both refuse 483,173, at the same token (the end counted as one). The 238 others are ONE
    class, `singleton`: a code list of one code (`{a}`), which the g4 refuses at its `}` — 100
    read here, 138 refused here at a later token. Documented since the first port
    (grammar.rkt's header: a compose's one-code `in` filter has no other form; 38 of the 1,098
    printed texts hold one).
  - So nothing was found to fix in descent.rkt or grammar.rkt. And the g4 reads no text of the
    corpus two ways: ANTLR, asked to detect ambiguity exactly (the bridge sets
    LL_EXACT_AMBIG_DETECTION and counts the reports), reports none on any text. ASCII letters,
    the URI's greed and the version's (`|` to a bracket, spaces and line breaks included) are
    ANTLR's too, character for character.
  The numbers are pinned in the test (TESTING.md says them).
- **The `comma` class, measured: a question for the owner.** The g4's URI character set writes
  `+-.`; ANTLR reads a RANGE, `+` to `.`, and the comma is in it (measured: ANTLR cuts
  `p^http://x/vs,q=1` as `p` `^` `http://x/vs,q=1`). The tokenizer reads three characters, so a
  comma ends a URI. NOT changed. What each reading does:
  - the 60 examples: nothing. ANTLR cuts all 60 as the tokenizer does and nests them the same.
  - what the printer and the decompiler write (1,098 texts; every compose the examples and the
    generated expressions compile to, decompiled): nothing. A URI is always followed by a space
    or a bracket there, so the compose -> text -> compose law holds under either. With ANTLR's
    reading put into lexer.rkt for one run (one character in `uri-char?`), every test of
    print, decompile, compile, workspace, support, the command line, the modules, the guide and
    the 60 examples passed; fhir-examples' and fhir's `.vcl` files hold no such comma.
  - a comma written against a URI (the 337 texts: every corpus text with `uri ,`, the space
    taken out, and 14 written): of the 305 that are expressions here, ANTLR refuses 275
    (`{a^http://vs,b=c}.d`, `^http://a/vs,(http://s)b`: the URI runs on to the next space or
    bracket) and reads 30 as something else (`p^http://x/vs,q=1`: one filter whose value set is
    `http://x/vs,q=1`; `^http://a/vs,^http://b/vs`: one value set). One is refused here and read
    by ANTLR: `(http://x/a,b)c`, a system whose URI holds a comma.
  - a URI that HOLDS a comma (legal in a URI: the specification asks only brackets to be
    percent-encoded) cannot be written under this reading: `compose->vcl` of a value set
    `http://x/vs,1` gives `^http://x/vs,1`, which reads back as a conjunction and is refused;
    of one whose tail looks like a filter, `http://x/vs,p=1`, it reads back as ANOTHER compose
    (the value set `http://x/vs` and the filter `p=1`), without a word. Under ANTLR's reading
    both read back. No corpus or guide text has such a URI. The manual's Limits say both sides.
    Not fixed: the decompiler could refuse a URI it cannot write (a comma here; under either
    reading a space, a bracket, `~`, `*`, a quote) — that is the decompiler's, and waits on
    which reading stands.
  Following the published file is one character in lexer.rkt and in lexer-rules.rkt, the
  lexer's own two checks, and the `comma` class leaving antlr-test; following the evident
  intent (every other character of the set is single, and `uri,next` reads as two things) is
  what stands.
- **The tokenizer is written by hand** (`parser/lexer.rkt`: `tokenize`, a scan of the string
  with one `substring` a token). The br-parser-tools lexer is `parser/lexer-rules.rkt` — the
  published token rules, unchanged but for its header, loaded by the tests alone. A Token is
  `parser/token.rkt`'s `token-struct` (type, val, offset, line, column, span): the fields and
  accessor names of brag's, so descent.rkt and parse.rkt changed one require line each, but
  its own struct — brag/support requires br-parser-tools' lexer generator, and with brag's
  struct every process that reads VCL declared it. parse.rkt's `grammar-tree` submodule turns
  the tokens into brag's when it asks the brag grammar (`brag-token`). Places are counted as
  the port counted them: a tab moves the column to the next multiple of eight; a line break
  inside a quoted value or a version starts a line; a return and its line feed are ONE
  position, so after one an offset is not the character's index plus one
  (grammar-corpus.rkt's `position-indexes` maps back). The error's words and place are the
  ones they were (thirty characters quoted at most).
  - **Held** (`tests/lexer-test.rkt`, 30 s): the same tokens — type, value, line, column,
    offset, span — or the same diagnostic, over the examples, generated texts and one-token
    changes (11,625 texts), every sequence of up to three tokens (12,719), EVERY string of up to
    four of the 32 characters (1,082,400: 120,117 tokens throughout, 962,283 an error), every
    string of up to six of the nine URI characters (597,870), and 22 texts about places: 0
    differ, at the first run. In a fresh namespace, parsing right and wrong texts leaves
    lexer-rules.rkt, `br-parser-tools/lex`, `br-parser-tools/lex-sre` and `brag/support`
    undeclared.
  - **Planted, then restored** (`git diff` after: none of it left): a version that does not
    stop at `(` in lexer.rkt — 237 texts differ in three of lexer-test's six cases, one of
    lexer.rkt's own 31 checks fails, and antlr-test finds 252 texts cut otherwise in neither
    class (three of its eight cases fail); descent-test cannot see it, both its sides reading
    the same tokens. `^(uri)` no longer read in descent.rkt — three of descent-test's five
    cases fail and antlr-test finds 1,766 texts in neither class (three of eight);
    descent.rkt's own 19 checks pass, which is what the two laws are for.
  - **Measured** (one machine, under load from other work; the two alternated, the least of
    seven; the copy at 2cad50e as "before"): tokenizing 24,209 corpus texts (232,761 tokens)
    196-214 ms -> 18-20 ms; text to AST for the same 236-282 -> 49-53 ms; a list of 20,000
    codes (160 KB) tokenized 29-44 -> 3.0 ms, to its AST 46-49 -> 22-24 ms; loading
    `vcl/parser/parse` in a new process 165-170 -> 131-137 ms (brag/support, the lexer
    generator's runtime and the generated tables are gone); `raco vcl` on that 20,000-code file
    364-406 -> 312-344 ms, on a small expression 203-230 -> 191-206 ms (a process start is
    most of both).
- **Found on the way, fixed: a scope directly inside a scope was printed as no expression**
  (print.rkt): `(http://a)((http://b)c)` printed `(http://a)(http://b)c`, which the grammar
  does not read (a `(system)` stands before a term or a bracketed expression). 25 of the 1,183
  generated expressions that are VCL did not print to text that reads back; the inner scope
  keeps its brackets now. tests/parse-test.rkt holds the print∘parse fixpoint over those
  1,183 too: all but one, the form the grammar has no way to write (a URI with a version as a
  `^` value with something after it: its version runs to the next bracket).
- descent-test.rkt takes its texts from grammar-corpus.rkt and gained the one-token changes
  (10,065 texts, 1,430 of them expressions; 0 disagreements); it takes 50 s.
- No text is read differently by this work: the tokens are the same by test, the parser did
  not change. The vendored g4 was fetched again that day: byte-identical (parser/SOURCE.txt).
- Left: `brag-lib` and `br-parser-tools-lib` stay dependencies (grammar.rkt, lexer-rules.rkt
  and the submodule that asks them are compiled with the package). A quoted value may hold a
  line break (the g4's `~["\\]`, ANTLR's too) though the specification's prose prohibits
  line breaks and asks "what about embedded newlines?": left as the g4 has it.
Tests 356 -> 404 (412 where ANTLR is asked, 70 s more); `raco test .` 57 s -> 1 min 24 s.

**A VCL expression as the Core IR's membership-program** (2026-12-11; the fhir repository's
`docs/core-ir.md` phase 7). `membership.rkt` (`vcl->membership : string [#:resolver r] ->
Result<MembershipProgram>`): the expression compiled to its compose (a compiler error is returned
as `vcl->compose` gives it), the implicit value set expanded by fhir-tx's terminology service over
the resolver given (R5's core package by default; fhir-tx is loaded by name, as workspace.rkt loads
`$expand`, and its absence is said) and lowered to `fhir/ir/membership`'s table: one entry per
member, the code systems whose codes are folded, and the marks that say where the answer is "cannot
say". Opt-in: nothing in vcl calls it; the terminology service's own route is behind
`FHIR_TX_MEMBERSHIP=ir` (fhir-tx). Tests 404 -> 411 (its 7; skipped with a note without fhir-tx).

**FHIR's codes through the generated core sets** (2026-12-14; the fhir repository's CLAUDE.md, "The
spec-driven sweep, over the core"). The modules where this language meets FHIR name a code of a
published code system as `(code:<set> "x")` from `fhir/core/r4/codes` or `fhir/core/r5/codes`
(generated from the core packages), a core extension by `ext:<name>` from `fhir/core/r4/extensions`,
and a set's codes by `code-set-codes` where a list was typed. `tests/spec-driven-test.rkt` holds
them to it, each exception named with its reason; the language's own words (lexer, parser,
printer, editor support) are not held. No answer changed.
