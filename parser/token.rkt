#lang racket/base

;;; token.rkt — a Token: what the tokenizer (lexer.rkt) makes and the parser (descent.rkt) reads.
;;;
;;; A Token is (token-struct type val offset line column span):
;;;   type    a symbol: URI SCODE QUOTED, or an operator's or mark's name (EQ IS-A … COMMA)
;;;   val     its text (a quoted value's without the quotes and escapes)
;;;   offset  where it starts, counted as a port counts positions: from 1, a return and the line
;;;           feed after it one position
;;;   line    from 1;  column  from 0, a tab moving to the next multiple of eight
;;;   span    its length in positions
;;; It has the fields and accessor names of brag's token structure (brag/support), which the
;;; tokens were until 2026-12-07 — and is defined here because brag/support requires
;;; br-parser-tools' lexer generator, which no program that reads VCL needs. The published token
;;; rules (lexer-rules.rkt) and the published grammar (grammar.rkt) still speak brag's tokens;
;;; the tests that ask them translate (parse.rkt's `grammar-tree` submodule).

(provide (struct-out token-struct))

(struct token-struct (type val offset line column span) #:transparent)
