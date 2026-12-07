#lang racket/base

;;; descent.rkt — THE PARSER of VCL: tokens -> a tree, by recursive descent, written by hand.
;;;
;;; The grammar it reads is published as HL7 publishes it (vcl.g4, vendored) and as a brag
;;; grammar ported from that rule for rule (grammar.rkt). Neither is what runs: this module is.
;;; brag's parser is general (it reads any context-free grammar) and costs time quadratic in a
;;; flat list — a value set of 800 enumerated codes took 1.4 s to parse, of 4,000 about half a
;;; minute — and VCL's grammar is decided by at most three tokens of lookahead, so it is read
;;; here directly, a function to a rule, in time linear in the tokens.
;;;
;;; The published grammar is held to this parser (tests/descent-test.rkt): for every text of the
;;; specification's examples, of the generated expressions and of every short sequence of tokens,
;;; the parser brag builds from grammar.rkt gives the tree this one gives, with the same places,
;;; or refuses at the token this one refuses at. The token refused is the first that no
;;; expression could hold where it stands. And the specification's own file is held to it
;;; (tests/antlr-test.rkt, where ANTLR is at hand): the parser ANTLR makes of vcl.g4 reads and
;;; refuses the same texts, at the same token, with the rules nested the same way — but for a
;;; code list of ONE code (`{a}`), which the g4 refuses and this reads (grammar.rkt says why).
;;;
;;; A Tree is brag's datum for the grammar: (vcl (expr …)), rule names as heads, tokens as their
;;; strings — the shape `lower` (ast.rkt) reads. A Locs is (hasheq Tree-node -> loc): where each
;;; `simpleExpr` node stood.
;;; A Refused is (refused at): the index of the token that cannot stand where it does; the number
;;; of tokens when the expression ends where more is needed.
;;; A Token is token.rkt's (what lexer.rkt makes).

(require racket/contract
         (only-in "token.rkt" token-struct? token-struct-type token-struct-val
                  token-struct-line token-struct-column token-struct-offset token-struct-span)
         (only-in fhir/diagnostic loc))

(provide (struct-out refused)
         (contract-out [descend (-> (listof token-struct?) (or/c (cons/c pair? hash?) refused?))]))

(struct refused (at) #:transparent)

;; the filter operators, by token type, and what each takes as its value
(define code-operators '(EQ IS-A IS-NOT-A DESC-OF GENERALIZES CHILD-OF DESC-LEAF EXISTS))
(define list-operators '(CARET NOT-IN))

;; descend : (listof Token) -> (cons Tree Locs) | Refused
(define (descend tokens)
  (define toks (list->vector tokens))
  (define n (vector-length toks))
  (define locs (make-hasheq))
  (let/ec fail
    ;; the reader's state: the index of the next token
    (define i 0)
    (define (type-at k) (and (< k n) (token-struct-type (vector-ref toks k))))
    (define (peek [ahead 0]) (type-at (+ i ahead)))
    ;; refuse : [how-far] -> escapes with the Refused at the next token, or at one after it
    (define (refuse [ahead 0]) (fail (refused (min n (+ i ahead)))))
    ;; take : symbol -> string   the next token, which must be of this type; its text
    (define (take type)
      (unless (eq? (peek) type) (refuse))
      (begin0 (token-struct-val (vector-ref toks i)) (set! i (add1 i))))

    ;; vcl : expr EOF
    (define (vcl)
      (define e (expr))
      (unless (= i n) (refuse))
      (list 'vcl e))
    ;; expr : subExpr [tail]
    (define (expr)
      (define head (sub-expr))
      (case (peek)
        [(COMMA) (list 'expr head (list 'tail (cons 'conjunction (repeated 'COMMA))))]
        [(SEMI) (list 'expr head (list 'tail (cons 'disjunction (repeated 'SEMI))))]
        [(DASH) (define d (take 'DASH)) (list 'expr head (list 'tail (list 'exclusion d (sub-expr))))]
        [else (list 'expr head)]))
    ;; repeated : symbol -> (listof string|Tree)   (SEP subExpr)+, flattened as brag gives it
    (define (repeated sep)
      (let loop ([acc '()])
        (if (eq? (peek) sep)
            (let* ([s (take sep)] [e (sub-expr)]) (loop (list* e s acc)))
            (reverse acc))))
    ;; subExpr : [systemUri] (simpleExpr | OPEN expr CLOSE)
    (define (sub-expr)
      (define system (and (system-uri-ahead?) (system-uri)))
      (define body
        (if (eq? (peek) 'OPEN)
            (let* ([o (take 'OPEN)] [e (expr)] [c (take 'CLOSE)]) (list o e c))
            (list (simple-expr))))
      (cons 'subExpr (if system (cons system body) body)))
    (define (system-uri-ahead?) (and (eq? (peek) 'OPEN) (eq? (peek 1) 'URI) (eq? (peek 2) 'CLOSE)))
    ;; systemUri : OPEN URI CLOSE
    (define (system-uri)
      (let* ([o (take 'OPEN)] [u (take 'URI)] [c (take 'CLOSE)]) (list 'systemUri o u c)))
    ;; simpleExpr : STAR | code | filter | includeVs   — located, as brag's syntax says
    (define (simple-expr)
      (define start i)
      (define node
        (cons 'simpleExpr
              (case (peek)
                [(STAR) (if (eq? (peek 1) 'DOT) (list (filter)) (list (take 'STAR)))]
                [(SCODE QUOTED) (if (or (memq (peek 1) code-operators) (memq (peek 1) list-operators)
                                        (memq (peek 1) '(REGEX DOT)))
                                    (list (filter))
                                    (list (code)))]
                [(CARET) (list (include-vs))]
                [(URI LCRLY) (list (filter))]
                [else (refuse)])))
      (hash-set! locs node (span-loc start i))
      node)
    ;; includeVs : CARET (URI | systemUri)
    (define (include-vs)
      (define c (take 'CARET))
      (list 'includeVs c (if (eq? (peek) 'URI) (take 'URI) (system-uri))))
    ;; filter : property op value | (code | codeList | STAR | URI | filterList) DOT property
    (define (filter)
      (case (peek)
        [(SCODE QUOTED)
         (define t (peek 1))
         (cond [(eq? t 'DOT) (of-filter (code))]
               ;; a code that begins a filter (in a filter list) and no operator after it: the
               ;; code could stand, what follows it cannot
               [(not (or (memq t code-operators) (memq t list-operators) (eq? t 'REGEX))) (refuse 1)]
               [else
                (define p (list 'property (code)))
                (define op (take t))
                (list 'filter p op
                      (cond [(memq t code-operators) (code)]
                            [(eq? t 'REGEX) (list 'str (take 'QUOTED))]
                            [else (list-value)]))])]
        [(STAR) (of-filter (take 'STAR))]
        [(URI) (of-filter (take 'URI))]
        [(LCRLY) (of-filter (brace-list))]
        [else (refuse)]))
    ;; of-filter : (string|Tree) -> Tree   source DOT property
    (define (of-filter source)
      (define d (take 'DOT))
      (list 'filter source d (list 'property (code))))
    ;; the value of `^` and `~^`: codeList | URI | filterList
    (define (list-value)
      (case (peek)
        [(URI) (take 'URI)]
        [(LCRLY) (brace-list)]
        [else (refuse)]))
    ;; brace-list : -> Tree   a codeList (codes) or a filterList (filters), told by its first item:
    ;; a code followed by `,` or `}` is a code list's
    (define (brace-list)
      (define open (take 'LCRLY))
      (define codes? (and (memq (peek) '(SCODE QUOTED)) (memq (peek 1) '(COMMA RCRLY))))
      (define item (if codes? code filter))
      (let loop ([acc (list (item) open)])
        (case (peek)
          [(COMMA) (let* ([c (take 'COMMA)] [x (item)]) (loop (list* x c acc)))]
          [(RCRLY) (cons (if codes? 'codeList 'filterList) (reverse (cons (take 'RCRLY) acc)))]
          [else (refuse)])))
    ;; code : SCODE | QUOTED
    (define (code)
      (case (peek)
        [(SCODE) (list 'code (take 'SCODE))]
        [(QUOTED) (list 'code (take 'QUOTED))]
        [else (refuse)]))
    ;; span-loc : index index -> loc   from the first token's start to the last one's end
    (define (span-loc from to)
      (define first (vector-ref toks from))
      (define last (vector-ref toks (sub1 to)))
      (loc #f (token-struct-line first) (add1 (token-struct-column first)) (token-struct-offset first)
           (- (+ (token-struct-offset last) (token-struct-span last)) (token-struct-offset first))))

    (if (zero? n) (refused 0) (cons (vcl) locs))))

(module+ test
  (require rackunit (only-in "lexer.rkt" tokenize))
  (define (tree s) (let ([r (descend (tokenize s))]) (if (refused? r) r (car r))))
  (check-equal? (tree "(http://l)(a;b)")
                '(vcl (expr (subExpr (systemUri "(" "http://l" ")") "("
                                     (expr (subExpr (simpleExpr (code "a"))) (tail (disjunction ";" (subExpr (simpleExpr (code "b"))))))
                                     ")"))))
  (check-equal? (tree "p^{q=1,r<<2}")
                '(vcl (expr (subExpr (simpleExpr (filter (property (code "p")) "^"
                                                         (filterList "{" (filter (property (code "q")) "=" (code "1")) ","
                                                                     (filter (property (code "r")) "<<" (code "2")) "}")))))))
  (check-equal? (tree "{a}.c") '(vcl (expr (subExpr (simpleExpr (filter (codeList "{" (code "a") "}") "." (property (code "c"))))))))
  ;; what is not VCL is refused, at the first token no expression could hold there (the number
  ;; of tokens: the expression ends too soon)
  (for ([s+at (in-list '(("a;b,c" 3) ("(http://l" 2) ("p=" 2) ("p/x" 2) ("{a,b=1}.c" 4) ("http://x" 1) ("a b" 1)
                         ("(a))" 3) ("{}" 1) ("{a=1,c}.p" 6) ("{a=1,c" 6) ("a - b - c" 3) ("^" 1) ("(http://l).p" 3)))])
    (check-equal? (tree (car s+at)) (refused (cadr s+at)) (car s+at)))
  ;; a long list is read in linear time
  (define long (string-append "(http://l)(" (apply string-append (for/list ([k 20000]) (format "c~a;" k))) "z)"))
  (define t0 (current-inexact-milliseconds))
  (check-true (pair? (tree long)))
  (check-true (< (- (current-inexact-milliseconds) t0) 2000)))
