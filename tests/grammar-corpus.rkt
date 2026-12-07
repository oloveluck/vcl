#lang racket/base

;;; grammar-corpus.rkt — the texts the grammar's tests ask their questions of. One corpus for the
;;; three laws: the parser in use against the parser brag builds from the published grammar
;;; (descent-test.rkt), against ANTLR's lexer and parser made from the specification's own vcl.g4
;;; (antlr-test.rkt), and the tokenizer in use against the published token rules (lexer-test.rkt).
;;;
;;;   examples        the specification's 60 examples (vendor/examples.txt)
;;;   generated       1,500 expressions over every form of the grammar, one in four broken
;;;   mutants         the examples with one token removed, doubled, swapped with the next, or
;;;                   replaced by a token of each kind — the text otherwise as written, so a
;;;                   replacement may join what stood beside it (a URI reads on through `;`)
;;;   token-sequences every sequence of up to n tokens, one token of each kind, a space between
;;;   strings-over    every string of up to n characters over an alphabet
;;;
;;; and two alphabets: one character of each kind the token rules tell apart (`characters`), and
;;; the few a URI turns on (`uri-characters`), for longer strings.

(require racket/runtime-path racket/file racket/string racket/list
         (only-in "../parser/lexer.rkt" tokenize)
         (only-in "../parser/token.rkt" token-struct-offset token-struct-span))

(provide examples generated mutants kinds token-sequences for-each-token-sequence
         strings-over for-each-string-over characters uri-characters
         token-spans position-indexes)

(define-runtime-path examples-file "vendor/examples.txt")
;; the specification's page shows some quotes typographically
(define (normalize s) (string-replace (string-replace s "“" "\"") "”" "\""))
(define examples
  (for/list ([l (in-list (file->lines examples-file))] #:unless (string=? (string-trim l) "")) (normalize l)))

;; one token of each kind the lexer makes
(define kinds '("a" "\"q\"" "http://x.org/cs" "=" "<<" "~<<" "<" "/" "^" "~^" ">>" "<!" "!!<" "?" "." "*" "-" "(" ")" "{" "}" ";" ","))

;; gen : random depth -> string   an expression over every form of the grammar, sometimes broken
(define (gen r depth)
  (define (pick . xs) (list-ref xs (random (length xs) r)))
  (define (code) (pick "a" "B" "10007-3" "\"B.1\"" "\"x y\"" "true"))
  (define (uri) (pick "http://x.org/cs" "http://x.org|1.0" "urn:oid:1.2"))
  (define (op) (pick "=" "<<" "~<<" "<" ">>" "<!" "!!<" "?"))
  (define (flist d) (string-append "{" (string-join (for/list ([k (add1 (random 3 r))]) (filt d)) ",") "}"))
  (define (clist) (string-append "{" (string-join (for/list ([k (add1 (random 3 r))]) (code)) ",") "}"))
  (define (filt d)
    (case (random (if (> d 0) 7 5) r)
      [(0 1) (string-append (code) (op) (code))]
      [(2) (string-append (code) "/\"a.*\"")]
      [(3) (string-append (code) (pick "^" "~^") (pick (clist) (string-append (uri) " ")))]
      [(4) (string-append (pick (code) "*" (clist) (string-append (uri) " ")) "." (code))]
      [else (string-append (code) (pick "^" "~^") (flist (sub1 d)))]))
  (define (simple d) (pick (code) "*" (filt d) (string-append "^" (uri) " ") (string-append "^(" (uri) ")")))
  (define (sub d)
    (string-append (if (zero? (random 3 r)) (string-append "(" (uri) ")") "")
                   (if (and (> d 0) (zero? (random 3 r))) (string-append "(" (expr (sub1 d)) ")") (simple d))))
  (define (expr d)
    (define head (sub d))
    (case (random 4 r)
      [(0) head]
      [(1) (string-join (cons head (for/list ([k (add1 (random 3 r))]) (sub d))) " , ")]
      [(2) (string-join (cons head (for/list ([k (add1 (random 3 r))]) (sub d))) " ; ")]
      [else (string-append head " - " (sub d))]))
  (define e (expr depth))
  ;; one in four is broken: a token dropped, doubled or swapped
  (if (zero? (random 4 r))
      (let* ([k (random (max 1 (string-length e)) r)] [cut (min (string-length e) (+ k 1 (random 3 r)))])
        (pick (string-append (substring e 0 k) (substring e cut))
              (string-append (substring e 0 k) (pick ";" "," ")" "(" "{" "}" "." "-" "^") (substring e k))))
      e))

;; generated : (listof string)   the same 1,500 every run
(define generated
  (let ([r (make-pseudo-random-generator)])
    (parameterize ([current-pseudo-random-generator r]) (random-seed 20261113))
    (for/list ([k 1500]) (gen r (random 3 r)))))

;; position-indexes : string -> (vectorof index)   a token's offset counts as a port counts
;; positions (from 1; a return and the line feed after it are ONE position), which is the index
;; of its character plus one except after such a pair inside a quoted value or a version: the
;; index of the character at each position (and, last, the length of the text)
(define (position-indexes s)
  (define n (string-length s))
  (list->vector
   (cons 0                                                         ; position 0 is no position
         (let loop ([i 0])
           (cond [(= i n) (list n)]
                 [(and (char=? (string-ref s i) #\return) (< (add1 i) n) (char=? (string-ref s (add1 i)) #\newline))
                  (cons i (loop (+ i 2)))]
                 [else (cons i (loop (add1 i)))])))))

;; token-spans : string (listof Token) -> (listof (cons start end))   where each token stands in
;; the text, as indexes of its characters
(define (token-spans s tokens)
  (define at (position-indexes s))
  (for/list ([t (in-list tokens)])
    (cons (vector-ref at (token-struct-offset t))
          (vector-ref at (+ (token-struct-offset t) (token-struct-span t))))))

;; mutants-of : string -> (listof string)   the text with one token removed, doubled, swapped
;; with the next, or replaced by a token of each kind; none when the text is not tokens throughout
(define (mutants-of s)
  (define spans (with-handlers ([exn:fail? (lambda (e) '())]) (token-spans s (tokenize s))))
  (define (text-of span) (substring s (car span) (cdr span)))
  ;; with : index string -> string   the text with the k-th token's characters replaced
  (define (with k replacement)
    (define span (list-ref spans k))
    (string-append (substring s 0 (car span)) replacement (substring s (cdr span))))
  (append*
   (for/list ([span (in-list spans)] [k (in-naturals)])
     (append (list (with k "")
                   (with k (string-append (text-of span) " " (text-of span))))
             (if (< (add1 k) (length spans))
                 (let ([next (list-ref spans (add1 k))])
                   (list (string-append (substring s 0 (car span)) (text-of next)
                                        (substring s (cdr span) (car next)) (text-of span)
                                        (substring s (cdr next)))))
                 '())
             (for/list ([kind (in-list kinds)] #:unless (string=? kind (text-of span))) (with k kind))))))

;; mutants : (listof string)   of the specification's examples
(define mutants (remove-duplicates (append-map mutants-of examples)))

;; for-each-token-sequence : natural (string -> any) -> void   every sequence of 1..n tokens
(define (for-each-token-sequence n proc)
  (let each ([tokens '()] [left n])
    (unless (null? tokens) (proc (string-join (reverse tokens) " ")))
    (unless (zero? left)
      (for ([k (in-list kinds)]) (each (cons k tokens) (sub1 left))))))
(define (token-sequences n)
  (define acc '())
  (for-each-token-sequence n (lambda (s) (set! acc (cons s acc))))
  (reverse acc))

;; One character of each kind the token rules tell apart: a letter, a digit; each mark that is a
;; token or part of one; the characters only a URI holds (`:` `_` `&` and `+`, which ANTLR reads
;; with `-.` as a range) and the one that begins its version (`|`); the quote and the backslash;
;; a space and a tab; a line feed and a return; a letter that is not ASCII's; a mark no rule has.
(define characters
  (string->list "a1-_:;,.=?^{}/!&+()*<>~|\"\\ \t\n\ré["))
;; … and the few a URI and what follows it turn on, for longer strings
(define uri-characters (string->list "a:,+.|( ;"))

;; for-each-string-over : (listof char) natural (string -> any) -> void   every string of 1..n
;; of the characters
(define (for-each-string-over alphabet n proc)
  (define buffer (make-string n))
  (let each ([length 0])
    (unless (zero? length) (proc (substring buffer 0 length)))
    (when (< length n)
      (for ([c (in-list alphabet)])
        (string-set! buffer length c)
        (each (add1 length))))))
(define (strings-over alphabet n)
  (define acc '())
  (for-each-string-over alphabet n (lambda (s) (set! acc (cons s acc))))
  (reverse acc))
