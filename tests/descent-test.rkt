#lang racket/base

;;; descent-test.rkt — the parser in use (parser/descent.rkt, written by hand) reads exactly
;;; the published grammar (parser/grammar.rkt, brag's port of the official vcl.g4).
;;;
;;; For every text below the two are asked the same tokens, and must give one answer: the same
;;; tree with every term at the same place, or a refusal at the same token (the end of the
;;; expression counted as one). The texts (tests/grammar-corpus.rkt): the specification's
;;; examples; expressions generated over every form of the grammar, one in four broken; the
;;; examples with one token removed, doubled, swapped or replaced; and EVERY sequence of up to
;;; four tokens, one token of each kind.

(require rackunit racket/runtime-path racket/list
         (only-in "../parser/lexer.rkt" tokenize)
         (only-in "../parser/descent.rkt" descend refused? refused-at)
         (submod "../parser/parse.rkt" grammar-tree)
         "grammar-corpus.rkt")

;; places : Tree Locs -> (listof (cons node loc))   every located node, in the tree's order
(define (places tree locs)
  (let walk ([t tree])
    (if (pair? t)
        (append (let ([l (hash-ref locs t #f)]) (if l (list (cons t l)) '())) (append-map walk t))
        '())))

;; one token of each kind the lexer makes (`kinds`, grammar-corpus.rkt)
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
  (for ([e (in-list examples)]) (check-equal? (agree e) 'both e)))

(test-case "generated expressions: descent accepts what brag accepts, with brag's tree"
  (define outcomes (map agree generated))
  ;; both kinds were met, in numbers
  (check-true (> (count (lambda (o) (eq? o 'both)) outcomes) 600))
  (check-true (> (count (lambda (o) (eq? o 'neither)) outcomes) 100)))

(test-case "the examples with one token removed, doubled, swapped or replaced: the same answer"
  (define outcomes (map agree mutants))
  (printf "  the examples with one token changed (~a texts): the same answer (~a are expressions)\n"
          (length mutants) (count (lambda (o) (eq? o 'both)) outcomes))
  (check-true (> (count (lambda (o) (eq? o 'both)) outcomes) 1000))
  (check-true (> (count (lambda (o) (eq? o 'neither)) outcomes) 5000)))

(define-runtime-path parse-module "../parser/parse.rkt")
(define-runtime-path grammar-module "../parser/grammar.rkt")
(test-case "reading an expression, right or wrong, loads no brag grammar"
  (parameterize ([current-namespace (make-base-empty-namespace)])
    (define parse-vcl (dynamic-require parse-module 'parse-vcl))
    (for ([text (in-list '("(http://loinc.org)(a;b)" "a;b,c" "( ( a )" "p=" "{a=1,c}.p"))]) (parse-vcl text))
    (check-false (module-declared? grammar-module #f))))

(test-case "every sequence of up to four tokens: the same answer"
  (define texts 1)                                         ; the empty one, which is neither's
  (define read 0)
  (for-each-token-sequence 4 (lambda (text)
                               (set! texts (add1 texts))
                               (when (eq? (agree text) 'both) (set! read (add1 read)))))
  (printf "  every sequence of up to four tokens of ~a kinds (~a texts): the same answer (~a are expressions)\n" (length kinds) texts read)
  (check-equal? texts (for/sum ([n (in-range 0 5)]) (expt (length kinds) n)))
  (check-true (> read 100)))
