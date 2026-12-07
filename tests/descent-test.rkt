#lang racket/base

;;; descent-test.rkt — the parser in use (parser/descent.rkt, written by hand) reads exactly
;;; the published grammar (parser/grammar.rkt, brag's port of the official vcl.g4).
;;;
;;; For every text below the two are asked the same tokens, and must give one answer: the same
;;; tree with every term at the same place, or a refusal at the same token (the end of the
;;; expression counted as one). The texts: the specification's examples; expressions generated over every form of the
;;; grammar, one in four broken; and EVERY sequence of up to four tokens, one token of each kind.

(require rackunit racket/runtime-path racket/file racket/string racket/list
         (only-in "../parser/lexer.rkt" tokenize)
         (only-in "../parser/descent.rkt" descend refused? refused-at)
         (submod "../parser/parse.rkt" grammar-tree))

(define-runtime-path examples "vendor/examples.txt")
(define (normalize s) (string-replace (string-replace s "“" "\"") "”" "\""))
(define corpus (for/list ([l (in-list (file->lines examples))] #:unless (string=? (string-trim l) "")) (normalize l)))

;; places : Tree Locs -> (listof (cons node loc))   every located node, in the tree's order
(define (places tree locs)
  (let walk ([t tree])
    (if (pair? t)
        (append (let ([l (hash-ref locs t #f)]) (if l (list (cons t l)) '())) (append-map walk t))
        '())))

;; one token of each kind the lexer makes
(define kinds '("a" "\"q\"" "http://x.org/cs" "=" "<<" "~<<" "<" "/" "^" "~^" ">>" "<!" "!!<" "?" "." "*" "-" "(" ")" "{" "}" ";" ","))
(define kind-tokens (map (lambda (k) (car (tokenize k))) kinds))

;; agree : string -> (or/c 'both 'neither)   which answer the two give; fails the check when they
;; differ. A text with something that is no token in it is neither's to read.
(define (agree s)
  (define toks (with-handlers ([exn:fail? (lambda (e) #f)]) (tokenize s)))
  (cond
    [(or (not toks) (null? toks)) 'neither]
    [else
     (define fast (descend toks))
     (define published (brag-refused-at toks kind-tokens))
     (cond [(and (not (refused? fast)) (not published))
            (define slow (brag-tree toks))
            (check-equal? (car fast) (car slow) s)
            (check-equal? (places (car fast) (cdr fast)) (places (car slow) (cdr slow)) s)
            'both]
           [else
            (unless (and (refused? fast) (equal? (refused-at fast) published))
              (check-equal? (if (refused? fast) (refused-at fast) 'reads) (or published 'reads)
                            (format "~s: where the parser refuses, and where the published grammar does" s)))
            'neither])]))

(test-case "the specification's examples: the same tree, the same places"
  (for ([e (in-list corpus)]) (check-equal? (agree e) 'both e)))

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

(test-case "generated expressions: descent accepts what brag accepts, with brag's tree"
  (define r (make-pseudo-random-generator))
  (parameterize ([current-pseudo-random-generator r]) (random-seed 20261113))
  (define outcomes (for/list ([k 1500]) (agree (gen r (random 3 r)))))
  ;; both kinds were met, in numbers
  (check-true (> (count (lambda (o) (eq? o 'both)) outcomes) 600))
  (check-true (> (count (lambda (o) (eq? o 'neither)) outcomes) 100)))

(define-runtime-path parse-module "../parser/parse.rkt")
(define-runtime-path grammar-module "../parser/grammar.rkt")
(test-case "reading an expression, right or wrong, loads no brag grammar"
  (parameterize ([current-namespace (make-base-empty-namespace)])
    (define parse-vcl (dynamic-require parse-module 'parse-vcl))
    (for ([text (in-list '("(http://loinc.org)(a;b)" "a;b,c" "( ( a )" "p=" "{a=1,c}.p"))]) (parse-vcl text))
    (check-false (module-declared? grammar-module #f))))

(test-case "every sequence of up to four tokens: the same answer"
  (define-values (texts read)
    (let each ([tokens '()] [left 4])
      (define text (string-join (reverse tokens) " "))
      (define outcome (if (null? tokens) 'neither (agree text)))
      (for/fold ([texts 1] [read (if (eq? outcome 'both) 1 0)]) ([k (in-list (if (zero? left) '() kinds))])
        (define-values (more more-read) (each (cons k tokens) (sub1 left)))
        (values (+ texts more) (+ read more-read)))))
  (printf "  every sequence of up to four tokens of ~a kinds (~a texts): the same answer (~a are expressions)\n" (length kinds) texts read)
  (check-equal? texts (for/sum ([n (in-range 0 5)]) (expt (length kinds) n)))
  (check-true (> read 100)))
