#lang racket/base

;;; lexer.rkt — THE TOKENIZER of VCL: source text -> its tokens, written by hand.
;;;
;;; The token rules are published as the specification publishes them (vcl.g4's lexer rules,
;;; vendored) and as a br-parser-tools lexer ported from those (lexer-rules.rkt). Neither is
;;; what runs: this module is. It scans the string a character at a time and cuts a token with
;;; one `substring`; the generated lexer went through a port, a position structure a token and a
;;; table walk a character, and brought the lexer generator into every process.
;;;
;;; The published rules are held to this tokenizer (tests/lexer-test.rkt): for the
;;; specification's examples, generated expressions, examples with one token changed, every
;;; short sequence of tokens and EVERY string of up to four characters with one character of each
;;; kind the rules tell apart, lexer-rules.rkt gives the tokens this gives — type, value, line,
;;; column, offset, span — or the same error at the same place. tests/antlr-test.rkt asks ANTLR's
;;; lexer, made from vcl.g4 itself, the same.
;;;
;;; The rules (the g4's, with `IN` named CARET, QUOTED_VALUE QUOTED, and `-` for `_`); of two
;;; that match, the longer; text no rule matches is an error:
;;;   URI      [a-zA-Z]+ ':' [uri-chars]+ ('|' version)?   — NOTE the character set eats `;`, `&`,
;;;            `^`, `{`, `}` and more; that is the g4's own and is why the grammar puts a system
;;;            URI in round brackets. A version is every character up to a `|`, `(` or `)`.
;;;   SCODE    [a-zA-Z0-9][-_a-zA-Z0-9]*
;;;   QUOTED   "..." where a backslash escapes ONLY `"` and `\`
;;;   marks    ~<< << <! < >> ~^ ^ !!< ? / = . * - ( ) { } ; ,
;;; Spaces and tabs are skipped; a line break outside a quoted value or a version is an error
;;; (the specification prohibits it). Letters and digits are ASCII's, as the g4 writes them.
;;;
;;; One reading of the g4 is ours: in the URI character set `[a-zA-Z0-9?=:;&_%+-.@#$^!{}/]` the
;;; three characters `+-.` are, as ANTLR reads a set, the RANGE `+`..`.`, which adds `,`. They are
;;; read here as the three characters (every other character of the set is listed singly, and a
;;; comma that touches a URI — `p^http://x/vs,q=1` — would otherwise never separate two filters).
;;; tests/antlr-test.rkt counts the texts ANTLR's lexer cuts otherwise for it, and nothing else.

(require racket/contract
         "token.rkt"
         (only-in fhir/diagnostic diagnostic loc raise-diagnostic))

(provide (contract-out
          ;; the tokens of an expression, without the skipped space; a lex error is raised as a
          ;; positioned diagnostic (exn:fail:diagnostic)
          [tokenize (-> string? (listof token-struct?))]))

;; ---- the characters the rules tell apart ----
(define (letter? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z)))
(define (digit? c) (char<=? #\0 c #\9))
;; uri-char? : char -> boolean   the g4's set, `+-.` three characters
(define (uri-char? c)
  (or (letter? c) (digit? c)
      (and (memv c '(#\? #\= #\: #\; #\& #\_ #\% #\+ #\- #\. #\@ #\# #\$ #\^ #\! #\{ #\} #\/)) #t)))
(define (code-char? c) (or (letter? c) (digit? c) (char=? c #\-) (char=? c #\_)))

;; the marks of one character
(define (mark-type c)
  (case c
    [(#\^) 'CARET] [(#\?) 'EXISTS] [(#\/) 'REGEX] [(#\=) 'EQ] [(#\.) 'DOT] [(#\*) 'STAR] [(#\-) 'DASH]
    [(#\() 'OPEN] [(#\)) 'CLOSE] [(#\{) 'LCRLY] [(#\}) 'RCRLY] [(#\;) 'SEMI] [(#\,) 'COMMA]
    [else #f]))

;; unescape : string -> string   a quoted value's text: `\"` and `\\` are the two escapes
(define (unescape s)
  (if (for/or ([c (in-string s)]) (char=? c #\\))
      (regexp-replace* #px"\\\\([\"\\\\])" s "\\1")
      s))

;; tokenize : string -> (listof Token)
;; The scan keeps, beside the index of the next character, where it is as a port that counts
;; lines says it: the position (a return and the line feed after it are one), the line, and the
;; column (a tab moves it to the next multiple of eight).
(define (tokenize str)
  (define n (string-length str))
  ;; at : index -> char | #f
  (define (at k) (and (< k n) (string-ref str k)))
  ;; advance : index index position line column -> (values position line column)   the place after
  ;; the characters from..to, which may hold tabs and line breaks (a quoted value's, a version's)
  (define (advance from to pos line col)
    (let loop ([k from] [pos pos] [line line] [col col])
      (if (= k to)
          (values pos line col)
          (let ([c (string-ref str k)])
            (cond [(char=? c #\newline) (loop (add1 k) (add1 pos) (add1 line) 0)]
                  [(char=? c #\return)
                   (loop (if (eqv? (at (add1 k)) #\newline) (+ k 2) (add1 k)) (add1 pos) (add1 line) 0)]
                  [(char=? c #\tab) (loop (add1 k) (add1 pos) line (+ col (- 8 (remainder col 8))))]
                  [else (loop (add1 k) (add1 pos) line (add1 col))])))))
  (let scan ([i 0] [pos 1] [line 1] [col 0] [acc '()])
    ;; plain : symbol index -> …   a token of characters that are no tab and no line break, i..end
    (define (plain type end)
      (define len (- end i))
      (scan end (+ pos len) line (+ col len)
            (cons (token-struct type (substring str i end) pos line col len) acc)))
    ;; spread : symbol string index -> …   a token whose characters may be any (a quoted value, a
    ;; URI with a version)
    (define (spread type val end)
      (define-values (pos* line* col*) (advance i end pos line col))
      (scan end pos* line* col* (cons (token-struct type val pos line col (- pos* pos)) acc)))
    (define (no-token) (unrecognized str i pos line col))
    (define c (at i))
    (cond
      [(not c) (reverse acc)]
      [(char=? c #\space) (scan (add1 i) (add1 pos) line (add1 col) acc)]
      [(char=? c #\tab) (scan (add1 i) (add1 pos) line (+ col (- 8 (remainder col 8))) acc)]
      [(letter? c)
       ;; a URI when letters, a colon and a URI character follow; else a code
       (define letters-end (let loop ([k (add1 i)]) (if (and (< k n) (letter? (string-ref str k))) (loop (add1 k)) k)))
       (cond
         [(and (eqv? (at letters-end) #\:) (let ([d (at (add1 letters-end))]) (and d (uri-char? d))))
          (define chars-end (let loop ([k (+ letters-end 2)]) (if (and (< k n) (uri-char? (string-ref str k))) (loop (add1 k)) k)))
          (if (eqv? (at chars-end) #\|)
              (let ([end (let loop ([k (add1 chars-end)])
                           (if (and (< k n) (not (memv (string-ref str k) '(#\| #\( #\))))) (loop (add1 k)) k))])
                (spread 'URI (substring str i end) end))
              (plain 'URI chars-end))]
         [else (plain 'SCODE (code-end str letters-end n))])]
      [(digit? c) (plain 'SCODE (code-end str (add1 i) n))]
      [(char=? c #\")
       (define end (quoted-end str (add1 i) n))
       (if end
           (spread 'QUOTED (unescape (substring str (add1 i) (sub1 end))) end)
           (no-token))]
      [(char=? c #\<)
       (case (at (add1 i))
         [(#\<) (plain 'IS-A (+ i 2))]
         [(#\!) (plain 'CHILD-OF (+ i 2))]
         [else (plain 'DESC-OF (add1 i))])]
      [(char=? c #\~)
       (cond [(and (eqv? (at (add1 i)) #\<) (eqv? (at (+ i 2)) #\<)) (plain 'IS-NOT-A (+ i 3))]
             [(eqv? (at (add1 i)) #\^) (plain 'NOT-IN (+ i 2))]
             [else (no-token)])]
      [(char=? c #\>) (if (eqv? (at (add1 i)) #\>) (plain 'GENERALIZES (+ i 2)) (no-token))]
      [(char=? c #\!)
       (if (and (eqv? (at (add1 i)) #\!) (eqv? (at (+ i 2)) #\<)) (plain 'DESC-LEAF (+ i 3)) (no-token))]
      [(mark-type c) => (lambda (type) (plain type (add1 i)))]
      [else (no-token)])))

;; code-end : string index index -> index   where the code whose characters run to `from` ends
(define (code-end str from n)
  (let loop ([k from]) (if (and (< k n) (code-char? (string-ref str k))) (loop (add1 k)) k)))

;; quoted-end : string index index -> index | #f   the index after the quote that closes the
;; quoted value whose text starts at `from`; #f when it does not close, or holds a backslash
;; before anything but `"` and `\`
(define (quoted-end str from n)
  (let loop ([k from])
    (cond [(= k n) #f]
          [else
           (define c (string-ref str k))
           (cond [(char=? c #\") (add1 k)]
                 [(char=? c #\\)
                  (and (< (add1 k) n) (memv (string-ref str (add1 k)) '(#\" #\\)) (loop (+ k 2)))]
                 [else (loop (add1 k))])])))

;; unrecognized : string index position line column -> !   the lex diagnostic for a character no
;; token starts with, at that character: the text up to the next space (thirty characters of it
;; at most) is quoted, and the three mistakes that can be told from the character are named
(define (unrecognized str i pos line col)
  (define c (string-ref str i))
  (define word
    (let ([limit (min (string-length str) (+ i 30))])
      (let loop ([k (add1 i)])
        (if (and (< k limit) (not (memv (string-ref str k) '(#\space #\tab #\return #\newline))))
            (loop (add1 k))
            (substring str i k)))))
  (raise-diagnostic
   (diagnostic 'vcl 'lex 'error
               (cond [(memv c '(#\newline #\return))
                      "a line break is not permitted in a VCL expression"]
                     [(char=? c #\")
                      (format "unrecognized text `~a` (a quoted value ends with `\"`, and only `\\\"` and `\\\\` are escapes)" word)]
                     [(or (char-alphabetic? c) (char-numeric? c))
                      (format "unrecognized text `~a` (a code with characters other than A-Z, a-z, 0-9, `-` and `_` is quoted)" word)]
                     [else (format "unrecognized text `~a`" word)])
               (loc #f line (add1 col) pos #f))))

(module+ test
  (require rackunit (only-in fhir/diagnostic exn:fail:diagnostic? exn:fail:diagnostic-diagnostic
                             diagnostic-message diagnostic-loc loc-line loc-column loc-position))
  (define (types s) (map token-struct-type (tokenize s)))
  (define (vals s) (map token-struct-val (tokenize s)))
  ;; the longer of two marks
  (check-equal? (types "concept~<<X") '(SCODE IS-NOT-A SCODE))
  (check-equal? (types "a<<b") '(SCODE IS-A SCODE))
  (check-equal? (types "a<!b") '(SCODE CHILD-OF SCODE))
  (check-equal? (types "a<b") '(SCODE DESC-OF SCODE))
  (check-equal? (types "a~^{x,y}") '(SCODE NOT-IN LCRLY SCODE COMMA SCODE RCRLY))
  (check-equal? (types "a!!<b>>c?d/e=f.*-g") '(SCODE DESC-LEAF SCODE GENERALIZES SCODE EXISTS SCODE REGEX SCODE EQ SCODE DOT STAR DASH SCODE))
  ;; a URI eats ; & ^ … until whitespace/paren — the g4's deliberate greed
  (check-equal? (types "^http://ex.org/vs?a=1;b=2") '(CARET URI))
  (check-equal? (types "(http://loinc.org)(a;b)") '(OPEN URI CLOSE OPEN SCODE SEMI SCODE CLOSE))
  ;; … but not a comma: `+-.` in the g4's set is read as three characters, not ANTLR's range
  (check-equal? (vals "p^http://x.org/vs+a-b.c,q=1") '("p" "^" "http://x.org/vs+a-b.c" "," "q" "=" "1"))
  ;; letters, a colon and a URI character make a URI; anything less is a code (and a colon no token)
  (check-equal? (types "urn:x") '(URI))
  (check-equal? (types "ab-c_1") '(SCODE))
  (check-equal? (types "1ab") '(SCODE))
  ;; URI|version keeps the version, which runs to a bracket or a `|`, spaces and all
  (check-equal? (vals "(http://x.org|2.1)") '("(" "http://x.org|2.1" ")"))
  (check-equal? (vals "^http://x.org|2.1 ; a (b)") '("^" "http://x.org|2.1 ; a " "(" "b" ")"))
  ;; quoting: only \" and \\ escape
  (check-equal? (vals "\"a\\\"b\\\\c\"") '("a\"b\\c"))
  (check-equal? (vals "\"\" \"x y\"") '("" "x y"))
  ;; a token knows where it stood (0-based column, 1-based offset, as brag counts)
  (define (wheres s)
    (for/list ([t (in-list (tokenize s))])
      (list (token-struct-line t) (token-struct-column t) (token-struct-offset t) (token-struct-span t))))
  (check-equal? (wheres "ab ; \"c d\"") '((1 0 1 2) (1 3 4 1) (1 5 6 5)))
  ;; … counted as a port counts: a tab moves the column to the next multiple of eight, a line
  ;; break inside a quoted value starts a line, a return and its line feed are one position
  (check-equal? (wheres "a\t;\tb") '((1 0 1 1) (1 8 3 1) (1 16 5 1)))
  (check-equal? (wheres "\"a\r\nb\" ; c") '((1 0 1 5) (2 3 7 1) (2 5 9 1)))
  (check-equal? (wheres "\"a\n\rb\" ; c") '((1 0 1 6) (3 3 8 1) (3 5 10 1)))
  ;; what is no token is a lex diagnostic at its first character, quoting the text that starts there
  (define (lex-error s)
    (with-handlers ([exn:fail:diagnostic? (lambda (e)
                                            (define d (exn:fail:diagnostic-diagnostic e))
                                            (define l (diagnostic-loc d))
                                            (list (diagnostic-message d) (loc-line l) (loc-column l) (loc-position l)))])
      (tokenize s) #f))
  (check-equal? (lex-error "a @b c") '("unrecognized text `@b`" 1 3 3))
  (check-equal? (lex-error "a ~b") '("unrecognized text `~b`" 1 3 3))
  (check-equal? (lex-error "a:") '("unrecognized text `:`" 1 2 2))
  ;; … thirty characters of it at most
  (check-equal? (car (lex-error (string-append "@" (make-string 40 #\z)))) (format "unrecognized text `@~a`" (make-string 29 #\z)))
  ;; the spec prohibits newlines (the message used to quote the text AFTER the line break)
  (check-equal? (lex-error "a\nb") '("a line break is not permitted in a VCL expression" 1 2 2))
  ;; a quoted value that does not close, or holds another escape
  (check-equal? (car (lex-error "p=\"a\\nb\"")) "unrecognized text `\"a\\nb\"` (a quoted value ends with `\"`, and only `\\\"` and `\\\\` are escapes)")
  (check-equal? (cdr (lex-error "p=\"a")) '(1 3 3))
  ;; ASCII letters and digits only, as the g4 writes them: other letters are quoted, or percent-encoded
  (check-equal? (types "\"café\"") '(QUOTED))
  (check-equal? (lex-error "(http://a)café")
                '("unrecognized text `é` (a code with characters other than A-Z, a-z, 0-9, `-` and `_` is quoted)" 1 14 14))
  (check-pred pair? (lex-error "(http://ä.org)x"))
  (check-pred pair? (lex-error "(ħttp://a.org)x")))
