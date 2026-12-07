#lang brag

; grammar.rkt — the official VCL ANTLR grammar (vcl.g4, vendored alongside) ported rule-for-rule
; to brag. Deviations from the g4, each deliberate and documented:
;   * `tail` is introduced because brag wants a named rule for the optional
;     (conjunction | disjunction | exclusion) group — same language.
;   * codeList accepts a SINGLE code (`{a}`): the g4 requires two+, but a decompiled compose
;     filter with op=in and a one-code value has no other faithful surface form; accepting the
;     singleton keeps compose->vcl->compose a fixpoint. Printing always uses the list form.
; (The tokenizer reads the g4's URI character set with `+-.` as three characters, not ANTLR's
; range from `+` to `.`, which would put the comma in a URI: lexer.rkt says why.)
; This grammar PUBLISHES what VCL text is, as a port of the specification's own grammar. It is
; not what reads an expression: descent.rkt is, written by hand, a function to a rule below, in
; time linear in the tokens. tests/descent-test.rkt builds the parser brag makes from this file
; and holds it to that one: the same tree and places, or a refusal at the same token. A change to
; the language is a change to descent.rkt AND here.
; That this port IS the g4 was by reading until 2026-12-07; tests/antlr-test.rkt now gives the
; g4 to ANTLR and holds its parser to descent.rkt (so to this file): the same texts read and
; refused, the same refused token, the same nesting of the rules below (`tail` aside, which the
; g4 does not name) — but for the code list of one code, counted there.

vcl         : expr
expr        : subExpr [tail]
tail        : conjunction | disjunction | exclusion
subExpr     : [systemUri] (simpleExpr | OPEN expr CLOSE)
conjunction : (COMMA subExpr)+
disjunction : (SEMI subExpr)+
exclusion   : DASH subExpr
simpleExpr  : STAR | code | filter | includeVs

includeVs   : CARET (URI | systemUri)
systemUri   : OPEN URI CLOSE
filter      : property EQ code
            | property IS-A code
            | property IS-NOT-A code
            | property DESC-OF code
            | property REGEX str
            | property CARET (codeList | URI | filterList)
            | property NOT-IN (codeList | URI | filterList)
            | property GENERALIZES code
            | property CHILD-OF code
            | property DESC-LEAF code
            | property EXISTS code
            | (code | codeList | STAR | URI | filterList) DOT property
filterList  : LCRLY filter (COMMA filter)* RCRLY
property    : code

codeList    : LCRLY code (COMMA code)* RCRLY
code        : SCODE | QUOTED
str         : QUOTED
