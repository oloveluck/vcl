#lang racket/base

;;; parse.rkt — string -> Result<VclExpr> (memoized, Result-not-exceptions — the cql pattern).
;;;
;;; text -> tokens (lexer.rkt, the tokenizer, written by hand) -> tree (descent.rkt, the parser,
;;; written by hand) -> AST (ast.rkt's `lower`). A lex error, a parse error and an empty text are
;;; an `err` carrying an invalid-encoding payload with the positioned diagnostic attached
;;; (fhir/diagnostic `attached-diagnostic`). The brag grammar (grammar.rkt) publishes what the
;;; parser reads and the br-parser-tools lexer (lexer-rules.rkt) what the tokenizer cuts; both
;;; are loaded by the tests alone, which hold each pair to one answer (the `grammar-tree`
;;; submodule below is the published grammar's side of that). Reading an expression loads
;;; neither brag nor br-parser-tools.

(require racket/contract
         "lexer.rkt" "ast.rkt" "descent.rkt"
         (only-in fhir/result/result ok err result?)
         (only-in fhir/result/result invalid-encoding)
         (only-in "token.rkt" token-struct-type token-struct-val token-struct-offset token-struct-line
                  token-struct-column token-struct-span)
         (only-in fhir/diagnostic diagnostic exn->diagnostic diagnostic->string attach-diagnostic!
                  refusal-diagnostic loc))

(provide (contract-out [parse-vcl (-> string? result?)]))

(define spec-url "https://build.fhir.org/ig/FHIR/ig-guidance/vcl.html")

;; the memo: text -> Result. A language server parses at every keystroke and the terminology
;; service compiles every implicit VCL url it meets, so it is BOUNDED: emptied at its limit
(define cache (make-hash))
(define cache-limit 4096)

;; parse-vcl : string -> Result<VclExpr>
(define (parse-vcl src)
  (hash-ref cache src
            (lambda ()
              (define r (parse-text src))
              (when (>= (hash-count cache) cache-limit) (hash-clear! cache))
              (hash-set! cache src r)
              r)))

;; parse-text : string -> Result<VclExpr>
(define (parse-text src)
  (with-handlers ([exn:fail? (lambda (e) (failure (exn->diagnostic e 'vcl)))])     ; text that is no token
    (define toks (tokenize src))
    (cond
      [(null? toks) (failure (diagnostic 'vcl 'parse 'error "the expression is empty" #f))]
      [else
       (define answer (descend toks))
       (if (refused? answer)
           (failure (refusal toks answer))
           (ok (lower (car answer) (located-in (cdr answer)))))])))

;; refusal : (listof Token) Refused -> diagnostic   "unexpected comma `,`" at the token that cannot
;; stand where it does; "the expression ends after `<<`", at the last token, when it ends too soon
(define (refusal toks r)
  (define end? (= (refused-at r) (length toks)))
  (define t (list-ref toks (if end? (sub1 (length toks)) (refused-at r))))
  (refusal-diagnostic 'vcl (token-struct-type t) (token-struct-val t)
                      (loc #f (token-struct-line t) (add1 (token-struct-column t)) (token-struct-offset t) (token-struct-span t))
                      #:end? end? #:unit "expression"))

;; failure : diagnostic -> err   the error payload, its message the positioned one-liner
(define (failure d)
  (err (attach-diagnostic! (invalid-encoding 'VCL spec-url (diagnostic->string d)) d)))
(define ((located-in locs) node) (hash-ref locs node #f))

(module+ test
  (require fhir/diagnostic (only-in fhir/result/result err-error ok? ok-value))
  (require rackunit (only-in racket/string string-join))
  (define (p s) (ok-value (parse-vcl s)))
  ;; the spec's Examples table, as AST shapes
  (check-equal? (p "B") (vcl-code "B"))
  (check-equal? (p "\"B.123\"") (vcl-code "B.123"))
  (check-equal? (p "*") (vcl-star))
  (check-equal? (p "concept << B") (vcl-filter "concept" 'is-a "B"))
  (check-equal? (p "parent = B") (vcl-filter "parent" '= "B"))
  (check-equal? (p "a , b") (vcl-conj (list (vcl-code "a") (vcl-code "b"))))
  (check-equal? (p "a ; b") (vcl-disj (list (vcl-code "a") (vcl-code "b"))))
  (check-equal? (p "^http://example.com/ValueSet/123")
                (vcl-include "http://example.com/ValueSet/123"))
  (check-equal? (p "(http://loinc.org)(a;b)")
                (vcl-sub (cons "http://loinc.org" #f)
                         (vcl-disj (list (vcl-code "a") (vcl-code "b")))))
  (check-equal? (p "(http://x.org|2.1)z")
                (vcl-sub (cons "http://x.org" "2.1") (vcl-code "z")))
  (check-equal? (p "property^{123,456}")
                (vcl-filter "property" 'in (vcl-code-list '("123" "456"))))
  (check-equal? (p "code/\"A[0-9]*\\\\.9\"") (vcl-filter "code" 'regex "A[0-9]*\\.9"))
  (check-equal? (p "ingredient?true") (vcl-filter "ingredient" 'exists "true"))
  (check-equal? (p "concept~<<929360061000036106")
                (vcl-filter "concept" 'is-not-a "929360061000036106"))
  ;; the R6 "of" operator, reversed arguments
  (check-equal? (p "B.codeprop") (vcl-of (vcl-code "B") "codeprop"))
  (check-equal? (p "{concept<B}.codeprop")
                (vcl-of (vcl-filter-list (list (vcl-filter "concept" 'descendent-of "B"))) "codeprop"))
  ;; nested filters (in with a filterList)
  (check-equal? (p "has_ingredient^{has_tradename=2201670}")
                (vcl-filter "has_ingredient" 'in
                            (vcl-filter-list (list (vcl-filter "has_tradename" '= "2201670")))))
  ;; exclusion
  (check-equal? (p "(a;b)-(c)")
                (vcl-excl (vcl-disj (list (vcl-code "a") (vcl-code "b"))) (vcl-code "c")))
  ;; a parse error is a Result, not an exception
  (check-false (ok? (parse-vcl "(((")))
  ;; diagnostics: the error payload carries one
  (define (diag s) (diagnostic->string (attached-diagnostic (err-error (parse-vcl s)))))
  (check-equal? (diag "(http://loinc.org)concept <<") "<input>:1:27: vcl parse error: the expression ends after `<<`")
  (check-equal? (diag "(http://loinc.org)concept << ,") "<input>:1:30: vcl parse error: unexpected comma `,`")
  ;; no expression at all (brag's words for it were "unexpected no-tokens `#f`", as fhirpath's were)
  (check-equal? (diag "") "vcl parse error: the expression is empty")
  (check-equal? (diag " \t ") "vcl parse error: the expression is empty")
  ;; each simple term remembers where it stood (line, column, position, span), for the compiler
  (define (where node) (let ([l (attached-loc node)]) (and l (list (loc-line l) (loc-column l) (loc-position l) (loc-span l)))))
  (check-equal? (map where (vcl-disj-exprs (p "abc ; (http://loinc.org)d ; concept << B")))
                (list '(1 1 1 3) #f '(1 29 29 12)))                     ; the middle one is a (system) group…
  (check-equal? (where (vcl-sub-expr (cadr (vcl-disj-exprs (p "abc ; (http://loinc.org)d ; concept << B")))))
                '(1 25 25 1))                                          ; …whose term is located
  ;; a value set of several thousand enumerated codes parses in well under a second (brag alone:
  ;; 1.4 s for 800, quadratic)
  (define codes (for/list ([k 5000]) (format "~a-~a" (+ 10000 k) (modulo k 10))))
  (define big (string-append "(http://loinc.org)(" (string-join codes ";") ")"))
  (define t0 (current-inexact-milliseconds))
  (check-equal? (length (vcl-disj-exprs (vcl-sub-expr (p big)))) 5000)
  (check-true (< (- (current-inexact-milliseconds) t0) 1000)))

;; The published grammar's side, for tests/descent-test.rkt (which holds the parser to it): what
;; the parser brag builds from grammar.rkt says of the same tokens.
(module+ grammar-tree
  (require (prefix-in g: "grammar.rkt")
           (only-in brag/support token)
           (only-in "token.rkt" token-struct)
           (only-in fhir/diagnostic tokens->last-position error-position))
  (provide brag-tree brag-refused-at)
  ;; brag-token : Token -> brag's token   the same token as brag's parser takes one
  (define (brag-token t)
    (token (token-struct-type t) (token-struct-val t) #:position (token-struct-offset t)
           #:line (token-struct-line t) #:column (token-struct-column t) #:span (token-struct-span t)))
  ;; token-thunk : (listof Token) -> (-> brag's token|void)   the tokens, one a call, as brag reads them
  (define (token-thunk toks)
    (lambda () (if (null? toks) (void) (begin0 (brag-token (car toks)) (set! toks (cdr toks))))))
  ;; brag-tree : (listof Token) -> (cons Tree Locs)   raises when the grammar does not accept them
  (define (brag-tree toks)
    (define-values (d locs) (syntax->datum/locs (g:parse (token-thunk toks))))
    (cons d locs))
  ;; error-at : (listof Token) -> an offset | #f   where brag's parser stops on the tokens; #f when
  ;; it reads them. It names a token; when the tokens run out, the last one.
  (define (error-at toks)
    (with-handlers ([exn:fail? error-position])
      (g:parse-to-datum (token-thunk toks))
      #f))
  ;; brag-refused-at : (listof Token) (listof Token) -> index | #f   the index of the token the
  ;; published grammar cannot take, the number of tokens when they run out, #f when it reads them.
  ;; brag names the last token for both "this token cannot stand here" and "more is needed after
  ;; it"; they are told apart exactly: more is needed when SOME token put after the last moves the
  ;; error past it (or makes a sentence). `kinds` holds one token of each kind to try.
  (define (brag-refused-at toks kinds)
    (define at (error-at toks))
    (define last-pos (tokens->last-position toks token-struct-offset))
    (cond
      [(not at) #f]
      [(< at last-pos) (for/first ([t (in-list toks)] [k (in-naturals)] #:when (= (token-struct-offset t) at)) k)]
      [(for/or ([kind (in-list kinds)])
         (define after (error-at (append toks (list (token-struct (token-struct-type kind) (token-struct-val kind)
                                                                  (+ last-pos 100000) 1 0 #f)))))
         (or (not after) (> after last-pos)))
       (length toks)]
      [else (sub1 (length toks))]))
  ;; syntax->datum/locs : syntax -> (values datum (hasheq datum-node -> loc))   brag's tree as the
  ;; datum `lower` reads, and where each simple term (a code, `*`, `^vs`, a filter) stood
  (define (syntax->datum/locs stx)
    (define locs (make-hasheq))
    (define (walk s)
      (define l (syntax->list s))
      (cond [l (define d (map walk l))
               (when (and (pair? d) (eq? (car d) 'simpleExpr) (syntax-line s))
                 (hash-set! locs d (loc #f (syntax-line s) (let ([c (syntax-column s)]) (and c (add1 c)))
                                        (syntax-position s) (syntax-span s))))
               d]
            [else (syntax-e s)]))
    (values (walk stx) locs)))
