# Testing vcl

## Results

| Suite | What it checks | Result |
|---|---|---|
| The VCL spec page's examples (`tests/vendor/examples.txt`, from its Examples table) | each expression parses, and printing it and parsing the print gives the same expression | 60/60 |
| The parser and the published grammar (`tests/descent-test.rkt`) | the parser that runs is written by hand (`parser/descent.rkt`); the parser brag builds from the published grammar (`parser/grammar.rkt`) gives the same tree with every term at the same place, or refuses at the same token — on the 60 examples, on 1,500 generated expressions (1,183 read, 317 refused), on the examples with one token removed, doubled, swapped or replaced (10,065 texts, 1,430 of them expressions) and on every sequence of up to four tokens, one of each of the 23 kinds (292,561 texts, 103 of them expressions); and no expression, right or wrong, loads the brag grammar | passes |
| The tokenizer and the published token rules (`tests/lexer-test.rkt`) | the tokenizer that runs is written by hand (`parser/lexer.rkt`); the br-parser-tools lexer that states the token rules (`parser/lexer-rules.rkt`) gives the same tokens — kind, value, line, column, offset, span — or the same error, word for word, at the same place: on the examples, the generated expressions and the examples with one token changed (11,625 texts), on every sequence of up to three tokens (12,719), on EVERY string of up to four characters with one character of each of the 32 kinds the rules tell apart (1,082,400) and of up to six of the nine a URI turns on (597,870); and no expression, right or wrong, loads the published rules, br-parser-tools or brag | 0 differ |
| The specification's grammar, given to ANTLR (`tests/antlr-test.rkt`; run where `VCL_ANTLR` names antlr-4.13.2-complete.jar and java is there, as the docs workflow does) | `parser/vcl.g4`, as vendored, read by ANTLR 4.13.2 with no warning; its lexer and parser against the tokenizer and the parser in use over 1,985,890 texts (the examples; what the printer and the decompiler write; generated expressions; one-token changes; commas written against a URI; every sequence of up to four tokens; every string of up to four of 32 characters and of up to six of nine). **Tokens**: the same on 1,982,034; the 3,856 others are one class, `comma` (the g4's `+-.` in the URI character set is a range to ANTLR, which holds the comma: a URI a comma touches is read on through it). **Parsers** (on the 489,938 texts that are tokens throughout; given ANTLR's tokens where the cut differs): both read 6,527, with the rules nested the same way; both refuse 483,173, at the same token; the 238 others are one class, `singleton` (a code list of one code, `{a}`, which the g4 refuses at its `}`: 100 read here, 138 refused here further on). The 60 examples and the 1,098 texts the printer and the decompiler write are cut the same by both. ANTLR, asked to detect ambiguity exactly, reports none: the g4 reads no text two ways | no difference outside the two classes |
| Long lists (`parser/parse.rkt`'s tests) | 5,000 enumerated codes parse in well under a second | passes |
| Decompile and compile | a compose decompiled to VCL and compiled again is the same compose | `decompile.rkt`'s tests |
| The guide (`tests/guide-test.rkt`) | every VCL example in guide.md compiles; its operator table is the compiler's; the worked example's compose and url, and the refusals it describes, are as written; the command line reads a `#lang vcl` file and places an error on the file's line | passes |
| The manual (`tests/docs-test.rkt`) | scribblings/vcl.scrbl renders with no broken reference to its own sections or bindings | passes |
| The command line (`tests/cli-test.rkt`) | a file name with no file is "cannot read" (exit 2), not an expression; codes with no code system are a compile error at the code (exit 1), at the command line and when a `#lang vcl` module is built; expressions with `.vcl` or `/` in them still compile | passes |

Expressions the spec allows but `ValueSet.compose` cannot express (a nested exclusion, conjoined
enumerations, a bare `*`, a code or a filter with no code system, an `exists` value other than
`true`/`false`, a comma inside a code of a `^{…}` list) are compile errors that say so, positioned
at the term, not approximations.

## Running them

```sh
raco test .          # all of them (404 checks; a minute and a half)
VCL_ANTLR=/path/to/antlr-4.13.2-complete.jar raco test tests/antlr-test.rkt   # ANTLR asked (8 more; 70 s)
```
