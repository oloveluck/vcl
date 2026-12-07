#lang racket/base

;;; lexer-test.rkt — the tokenizer in use (parser/lexer.rkt, written by hand) makes exactly the
;;; tokens of the published token rules (parser/lexer-rules.rkt, a br-parser-tools lexer ported
;;; from vcl.g4's lexer rules).
;;;
;;; For every text below the two must give one answer: the same tokens — type, value, line,
;;; column, offset, span — or the same error, word for word, at the same place. The texts: the
;;; specification's examples; the generated expressions; the examples with one token changed;
;;; every sequence of up to three tokens; EVERY string of up to four characters with one
;;; character of each kind the rules tell apart (32 of them: 1,082,400 strings), and of up to six
;;; over the nine a URI and what follows it turn on (597,870). And reading an expression loads
;;; neither the published rules nor the lexer generator.

(require rackunit racket/runtime-path racket/list
         (prefix-in hand: (only-in "../parser/lexer.rkt" tokenize))
         (prefix-in rules: (only-in "../parser/lexer-rules.rkt" tokenize))
         (prefix-in hand: "../parser/token.rkt")
         (prefix-in rules: (only-in brag/support token-struct-type token-struct-val token-struct-line
                                    token-struct-column token-struct-offset token-struct-span))
         (only-in fhir/diagnostic exn:fail:diagnostic? exn:fail:diagnostic-diagnostic
                  diagnostic-lang diagnostic-phase diagnostic-severity diagnostic-message diagnostic-loc
                  loc-source loc-line loc-column loc-position loc-span)
         "grammar-corpus.rkt")

;; An Outcome is (listof (list type val line column offset span)) | (list 'error diagnostic-parts)
;; outcome : (string -> tokens) accessors… string -> Outcome
(define ((outcome tokenize type val line column offset span) s)
  (with-handlers ([exn:fail:diagnostic?
                   (lambda (e)
                     (define d (exn:fail:diagnostic-diagnostic e))
                     (define l (diagnostic-loc d))
                     (list 'error (diagnostic-lang d) (diagnostic-phase d) (diagnostic-severity d) (diagnostic-message d)
                           (and l (list (loc-source l) (loc-line l) (loc-column l) (loc-position l) (loc-span l)))))])
    (for/list ([t (in-list (tokenize s))])
      (list (type t) (val t) (line t) (column t) (offset t) (span t)))))
(define by-hand
  (outcome hand:tokenize hand:token-struct-type hand:token-struct-val hand:token-struct-line
           hand:token-struct-column hand:token-struct-offset hand:token-struct-span))
(define by-rules
  (outcome rules:tokenize rules:token-struct-type rules:token-struct-val rules:token-struct-line
           rules:token-struct-column rules:token-struct-offset rules:token-struct-span))

;; A Tally counts the texts asked: those that are tokens throughout, those with an error, those
;; on which the two differ (the first few kept, to say)
(struct tally ([tokens #:mutable] [errors #:mutable] [differ #:mutable] [first #:mutable]))
(define (new-tally) (tally 0 0 0 '()))
;; ask! : Tally string -> void
(define (ask! t s)
  (define a (by-hand s))
  (define b (by-rules s))
  (cond [(not (equal? a b))
         (set-tally-differ! t (add1 (tally-differ t)))
         (when (< (length (tally-first t)) 5) (set-tally-first! t (cons (list s a b) (tally-first t))))]
        [(and (pair? a) (eq? (car a) 'error)) (set-tally-errors! t (add1 (tally-errors t)))]
        [else (set-tally-tokens! t (add1 (tally-tokens t)))]))
;; same : string Tally -> void   the check, and the line that says the numbers
(define (same name t)
  (printf "  ~a: ~a texts, ~a tokens throughout, ~a an error; the two differ on ~a\n"
          name (+ (tally-tokens t) (tally-errors t) (tally-differ t)) (tally-tokens t) (tally-errors t) (tally-differ t))
  (check-equal? (tally-differ t) 0 (format "~a: ~s" name (reverse (tally-first t)))))

(test-case "the specification's examples, the generated expressions, the examples with one token changed"
  (define t (new-tally))
  (for ([s (in-list examples)]) (ask! t s))
  (for ([s (in-list generated)]) (ask! t s))
  (for ([s (in-list mutants)]) (ask! t s))
  (same "examples, generated, mutants" t)
  (check-true (> (tally-tokens t) 2500)))

(test-case "every sequence of up to three tokens"
  (define t (new-tally))
  (for-each-token-sequence 3 (lambda (s) (ask! t s)))
  (same "every sequence of up to three tokens" t)
  (check-equal? (+ (tally-tokens t) (tally-errors t)) (for/sum ([n (in-range 1 4)]) (expt (length kinds) n))))

(test-case "every string of up to four characters, one character of each kind"
  (define t (new-tally))
  (for-each-string-over characters 4 (lambda (s) (ask! t s)))
  (same (format "every string of up to four of ~a characters" (length characters)) t)
  (check-equal? (+ (tally-tokens t) (tally-errors t) (tally-differ t))
                (for/sum ([n (in-range 1 5)]) (expt (length characters) n)))
  ;; both kinds were met, in numbers
  (check-true (> (tally-tokens t) 100000))
  (check-true (> (tally-errors t) 100000)))

(test-case "every string of up to six characters a URI turns on"
  (define t (new-tally))
  (for-each-string-over uri-characters 6 (lambda (s) (ask! t s)))
  (same (format "every string of up to six of ~a characters" (length uri-characters)) t)
  (check-equal? (+ (tally-tokens t) (tally-errors t) (tally-differ t))
                (for/sum ([n (in-range 1 7)]) (expt (length uri-characters) n))))

(test-case "places: tabs, line breaks inside a quoted value and a version, letters that are not ASCII's"
  (define t (new-tally))
  (for ([s (in-list '("\"a\r\nb\" ; c" "\"a\nb\" ; c" "\"a\rb\" ; c" "\"a\n\rb\" ; c" "a\t;\tb" "\"\t\";b" "\"é\";b @"
                      "http://x|1\r\n2 (a)" "a\r\nb" "\"a\r\n\" \r\n" "\"😀\" a ; b" "\t\ta\t \tb" "\"\r\" \n"
                      "\"a\r\n\" @zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz b"
                      "urn:x|\t\r\n\t(a\t)" "p=\"a\\nb\"" "p=\"a" "(http://a)café" "(ħttp://a.org)x" "a @b c"
                      "\"a\\\"b\\\\c\" \"\\\\\" \"\\\"\" \"\"" "\"\\"))])
    (ask! t s))
  (same "places" t))

(define-runtime-path parse-module "../parser/parse.rkt")
(define-runtime-path rules-module "../parser/lexer-rules.rkt")
(test-case "reading an expression, right or wrong, loads neither the published token rules nor a lexer generator"
  (parameterize ([current-namespace (make-base-empty-namespace)])
    (define parse-vcl (dynamic-require parse-module 'parse-vcl))
    (for ([text (in-list '("(http://loinc.org)(a;b)" "a;b,c" "a @b" "p=\"a" "a\nb" "p=" "(http://ä.org)x" "\"q\" << 'x'"))]) (parse-vcl text))
    (check-false (module-declared? rules-module #f))
    (for ([m (in-list '(br-parser-tools/lex br-parser-tools/lex-sre brag/support))])
      (check-false (module-declared? m #f) (format "~a" m)))))
