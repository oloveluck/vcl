#lang racket/base

;;; antlr-test.rkt — the specification's own grammar (parser/vcl.g4, vendored verbatim) given to
;;; ANTLR, and its lexer and parser held to the tokenizer and the parser in use.
;;;
;;; Run where the environment variable VCL_ANTLR names ANTLR 4's complete jar
;;; (antlr-4.13.2-complete.jar) and `java` and `javac` are on the PATH; otherwise it says so and
;;; checks nothing. The file is given to ANTLR as it is: nothing is added (its first rule ends
;;; with EOF already); it is copied as VCL.g4, the name its `grammar VCL;` line asks for.
;;;
;;; What is asked, over the texts of tests/grammar-corpus.rkt — the specification's examples;
;;; what the printer and the decompiler write for them and for the generated expressions; the
;;; generated expressions; the examples with one token changed; texts with a comma written
;;; against a URI; every sequence of up to four tokens; every string of up to four characters,
;;; one character of each kind the token rules tell apart; every string of up to six of the
;;; characters a URI turns on (1,985,890 texts, about a minute):
;;;
;;;   the tool reads the grammar with no error and no warning;
;;;   TOKENS — ANTLR's lexer cuts a text into the tokens the tokenizer in use (parser/lexer.rkt)
;;;     makes, each of the same kind at the same characters, and stops at the same character
;;;     when the text holds something that is no token;
;;;   VERDICT — ANTLR's parser reads a text exactly when the parser in use (parser/descent.rkt)
;;;     does;
;;;   PLACE — a text both refuse is refused at the same token (the end of the text counted as one);
;;;   NESTING — a text both read is nested the same way: the same rules around the same tokens;
;;;   and ANTLR, asked to detect ambiguity exactly, finds no text the g4 reads two ways.
;;;
;;; Every difference is of one of two classes, each a documented difference from the g4, each
;;; counted here and none hidden:
;;;
;;;   `comma`      (the lexer) the g4's URI character set writes `+-.`, which ANTLR reads as the
;;;                RANGE from `+` to `.` — and the comma is in that range. The tokenizer reads the
;;;                three characters (lexer.rkt says why). So a URI that a comma touches is cut at
;;;                the comma here and read on through it by ANTLR. On such a text the PARSERS are
;;;                still compared: the parser in use is given ANTLR's tokens.
;;;   `singleton`  (the parser) a code list of ONE code, `{a}`: the g4 asks for two or more, the
;;;                grammar here takes one (grammar.rkt says why: a compose's `in` filter with one
;;;                code has no other form). ANTLR refuses such a text at the `}`.
;;;
;;; What the printer and the decompiler write (`printed` below) is in neither class by the
;;; lexer: a URI is always followed by a space or a bracket there.
;;;
;;; tests/antlr/Check.java only runs the generated lexer and parser and prints; the comparing is here.

(require rackunit racket/list racket/string racket/file racket/port racket/system racket/runtime-path
         (only-in "../parser/lexer.rkt" tokenize)
         (only-in "../parser/descent.rkt" descend refused? refused-at)
         "../parser/token.rkt"
         (only-in "../parser/parse.rkt" parse-vcl)
         (only-in "../compile.rkt" vcl-print vcl->compose)
         (only-in "../decompile.rkt" compose->vcl)
         (only-in fhir/result/result ok? ok-value)
         (only-in fhir/diagnostic exn:fail:diagnostic? exn:fail:diagnostic-diagnostic diagnostic-loc loc-position)
         "grammar-corpus.rkt")

(define-runtime-path bridge "antlr/Check.java")
(define-runtime-path official-grammar "../parser/vcl.g4")

(define jar (getenv "VCL_ANTLR"))
(define java (find-executable-path "java"))
(define javac (find-executable-path "javac"))

;; run : path string … -> (values exit-code output)   a program run with no JVM chatter, its two
;; outputs as one text
(define (run program . args)
  (define out (open-output-string))
  (define code
    (parameterize ([current-output-port out] [current-error-port out]
                   [current-environment-variables (environment-variables-copy (current-environment-variables))])
      (putenv "JAVA_TOOL_OPTIONS" "")
      (apply system*/exit-code program args)))
  (values code (string-join (filter (lambda (l) (not (regexp-match? #rx"^Picked up " l))) (string-split (get-output-string out) "\n")) "\n")))

;; ---- what ANTLR says ----

;; the g4's token names -> the names the tokens have here
(define (token-type name)
  (case name
    [("IN") 'CARET] [("QUOTED_VALUE") 'QUOTED]
    [else (string->symbol (string-replace name "_" "-"))]))

;; An Asked is what ANTLR said of one text: (asked lex-error syntax-errors refused-at tree tokens):
;; lex-error the index of the first character no lexer rule takes, or #f; refused-at the index of
;; the token its first syntax error is at, 'end, or #f; tree the parse's nesting; tokens as
;; (list type start end), indexes of characters; ambiguities how many times ANTLR's prediction,
;; asked for exact detection, said the grammar reads the text two ways
(struct asked (lex-error syntax-errors refused-at tree tokens ambiguities))

;; escaped : string -> string   a text on one line, for the bridge
(define (escaped s)
  (string-replace (string-replace (string-replace s "\\" "\\\\") "\n" "\\n") "\r" "\\r"))

;; ask : (listof string) (string Asked -> any) -> natural   ANTLR's lexer and parser over the
;; texts; each text is handed on with what ANTLR said of it, in order; how many were answered
(define (ask texts answered)
  (define work (make-temporary-file "vcl-antlr-~a" 'directory))
  (dynamic-wind
   void
   (lambda ()
     (copy-file official-grammar (build-path work "VCL.g4"))
     (copy-file bridge (build-path work "Check.java"))
     (call-with-output-file (build-path work "texts.txt")
       (lambda (out) (for ([text (in-list texts)]) (write-string (escaped text) out) (newline out))))
     (parameterize ([current-directory work])
       (define-values (tool-code tool-said) (run java "-jar" jar "-Werror" "VCL.g4"))
       (check-equal? (list tool-code tool-said) (list 0 "") "ANTLR reads the grammar with no error and no warning")
       (define-values (javac-code javac-said)
         (apply run javac "-cp" jar "-d" "classes" (for/list ([f (in-list (directory-list work))] #:when (regexp-match? #rx"[.]java$" (path->string f))) (path->string f))))
       (check-equal? javac-code 0 javac-said)
       (define code
         (parameterize ([current-environment-variables (environment-variables-copy (current-environment-variables))])
           (putenv "JAVA_TOOL_OPTIONS" "")
           (with-output-to-file "answers.txt"
             (lambda () (parameterize ([current-error-port (open-output-nowhere)])
                          (system*/exit-code java "-cp" (format "~a:classes" jar) "Check" "texts.txt" (number->string (length texts))))))))
       (check-equal? code 0 "the bridge ran")
       (call-with-input-file "answers.txt"
         (lambda (in)
           (for/sum ([line (in-lines in)] [text (in-list texts)])
             (define fields (string-split line "\t" #:trim? #f))
             (answered
              text
              (asked (and (not (equal? (list-ref fields 1) "-")) (string->number (list-ref fields 1)))
                     (string->number (list-ref fields 2))
                     (let ([at (list-ref fields 3)])
                       (cond [(equal? at "-") #f] [(equal? at "end") 'end] [else (string->number at)]))
                     (list-ref fields 4)
                     (for/list ([t (in-list (string-split (list-ref fields 5)))])
                       (define parts (string-split t ":"))
                       (list (token-type (car parts)) (string->number (cadr parts)) (add1 (string->number (caddr parts)))))
                     (string->number (list-ref fields 6))))
             1)))))
   (lambda () (delete-directory/files work))))

;; antlr-cut : Asked -> (values (listof (list type start end)) index|#f)   the tokens before the
;; first text no rule takes, and where that is
(define (antlr-cut a)
  (define stop (asked-lex-error a))
  (values (if stop (filter (lambda (t) (< (cadr t) stop)) (asked-tokens a)) (asked-tokens a)) stop))

;; antlr-nesting : Asked -> string   its tree without the EOF it ends with
(define (antlr-nesting a) (regexp-replace #rx" [$][)]$" (asked-tree a) ")"))

;; ---- what the tokenizer and the parser in use say, in the same terms ----

;; our-cut : string -> (values (listof Token) (listof (list type start end)) index|#f)   the tokens
;; before the first text that is no token, where each stands, and where that text is
(define (our-cut s)
  (define-values (tokens stop)
    (with-handlers ([exn:fail:diagnostic?
                     (lambda (e)
                       (define at (vector-ref (position-indexes s) (loc-position (diagnostic-loc (exn:fail:diagnostic-diagnostic e)))))
                       (values (tokenize (substring s 0 at)) at))])
      (values (tokenize s) #f)))
  (values tokens
          (for/list ([t (in-list tokens)] [span (in-list (token-spans s tokens))])
            (list (token-struct-type t) (car span) (cdr span)))
          stop))

;; as-tokens : string (listof (list type start end)) -> (listof Token)   ANTLR's cut of a text, as
;; tokens the parser in use takes
(define (as-tokens s cut)
  (for/list ([t (in-list cut)])
    (token-struct (car t) (substring s (cadr t) (caddr t)) (add1 (cadr t)) 1 (cadr t) (- (caddr t) (cadr t)))))

;; A Reading is what the parser in use says of some tokens: (cons 'reads nesting) |
;; (cons 'refuses index|'end), the index that of the refused token's first character
;; reading : (listof Token) (listof (list type start end)) -> Reading
(define (reading tokens cut)
  (define answer (descend tokens))
  (cond [(refused? answer)
         (cons 'refuses (if (= (refused-at answer) (length tokens)) 'end (cadr (list-ref cut (refused-at answer)))))]
        [else
         ;; the tree's leaves are the tokens, in order: each is said by where it starts; `tail`
         ;; is the one rule the g4 does not have
         (define starts (map cadr cut))
         (define (leaf) (begin0 (number->string (car starts)) (set! starts (cdr starts))))
         (cons 'reads
               (let walk ([t (car answer)])
                 (cond [(not (pair? t)) (leaf)]
                       [else
                        (define parts (string-join (for/list ([part (in-list (cdr t))]) (walk part)) " "))
                        (if (eq? (car t) 'tail) parts (format "(~a ~a)" (car t) parts))])))]))

;; antlr-reading : Asked -> Reading
(define (antlr-reading a)
  (if (zero? (asked-syntax-errors a)) (cons 'reads (antlr-nesting a)) (cons 'refuses (asked-refused-at a))))

;; singleton-closes : (listof (list type start end)) -> (listof index)   where the `}` of each
;; `{ code }` in the tokens starts
(define (singleton-closes cut)
  (let loop ([cut cut])
    (cond [(or (null? cut) (null? (cdr cut)) (null? (cddr cut))) '()]
          [(and (eq? (car (car cut)) 'LCRLY) (memq (car (cadr cut)) '(SCODE QUOTED)) (eq? (car (caddr cut)) 'RCRLY))
           (cons (cadr (caddr cut)) (loop (cdr cut)))]
          [else (loop (cdr cut))])))

;; comma-class? : string cut cut -> boolean   the two cuts differ first at a URI that ANTLR reads
;; on through a comma: where the tokenizer ends the URI at the comma, or — the comma standing
;; directly after the scheme's colon, so that nothing of a URI follows it here — reads the
;; scheme's letters as a code and stops at the colon
(define (comma-class? s ours theirs)
  (let loop ([ours ours] [theirs theirs])
    (cond [(or (null? ours) (null? theirs)) #f]
          [(equal? (car ours) (car theirs)) (loop (cdr ours) (cdr theirs))]
          [else
           (define a (car ours))
           (define b (car theirs))
           (and (eq? (car b) 'URI) (= (cadr a) (cadr b)) (< (caddr a) (caddr b))
                (case (car a)
                  [(URI) (char=? (string-ref s (caddr a)) #\,)]
                  [(SCODE) (and (null? (cdr ours)) (char=? (string-ref s (caddr a)) #\:) (char=? (string-ref s (add1 (caddr a))) #\,))]
                  [else #f]))])))

;; ---- the texts ----

;; printed : (listof string)   what the printer writes for each expression of the examples and the
;; generated texts, and what the decompiler writes for each compose they compile to
(define printed
  (remove-duplicates
   (append*
    (for/list ([s (in-list (append examples generated))])
      (define r (parse-vcl s))
      (cond [(ok? r)
             (define compose (vcl->compose (ok-value r)))
             (cons (vcl-print (ok-value r))
                   (if (ok? compose) (list (compose->vcl (ok-value compose))) '()))]
            [else '()])))))

;; comma-texts : (listof string)   texts in which a comma touches a URI: every text of the
;; examples, the generated and the printed ones where a comma follows a URI after spaces, with
;; the spaces taken out; and a few written for it
(define comma-texts
  (remove-duplicates
   (append
    '("p^http://x/vs,q=1" "^http://a/vs,^http://b/vs" "(http://s)(p^http://x/vs,q=1)" "(http://s)(p~^http://x/vs,q<<b,r=c)"
      "{a^http://vs,b=c}.d" "(http://s)p^{q^http://x/vs,r=1}" "^http://x/a,b" "(http://x/a,b)c" "(http://s)(http://x/vs.p,q=1)"
      "(http://s)(http://x/vs .p,q=1)" "^http://a/vs,(http://s)b" "^http://a/vs,*" "(http://s)(a,^http://x/vs)" "urn:a,b.c")
    (append*
     (for/list ([s (in-list (append examples generated printed))])
       (define tokens (with-handlers ([exn:fail? (lambda (e) '())]) (tokenize s)))
       (define spans (token-spans s tokens))
       ;; the gaps to close: between a URI without a version and the comma after it
       (define gaps
         (for/list ([t (in-list tokens)] [span (in-list spans)] [next (in-list (if (pair? tokens) (cdr tokens) '()))] [next-span (in-list (if (pair? spans) (cdr spans) '()))]
                    #:when (and (eq? (token-struct-type t) 'URI) (eq? (token-struct-type next) 'COMMA)
                                (not (regexp-match? #rx"[|]" (token-struct-val t))) (< (cdr span) (car next-span))))
           (cons (cdr span) (car next-span))))
       (if (null? gaps)
           '()
           (list (for/fold ([text s]) ([gap (in-list (reverse gaps))])
                   (string-append (substring text 0 (car gap)) (substring text (cdr gap)))))))))))

;; A Count is a mutable tally by name
(define counts (make-hash))
(define (count! . names) (for ([name (in-list names)]) (hash-update! counts name add1 0)))
(define (counted name) (hash-ref counts name 0))
(define kept (make-hash))                                  ; name -> the first few texts, to show
(define (keep! name text) (when (< (length (hash-ref kept name '())) 4) (hash-update! kept name (lambda (l) (append l (list text))) '())))
;; the differences of neither class (the first few), each (list text ANTLR's ours)
(define unexplained '())
(define (unexplained! s theirs ours) (when (< (length unexplained) 10) (set! unexplained (append unexplained (list (list s theirs ours))))))

;; compare! : string string Asked -> void   one text asked; tallies under the group's name and
;; under "all", and keeps a difference that is of neither class
(define (compare! group s a)
  (define (tally! . names) (for ([name (in-list names)]) (count! (cons "all" name) (cons group name))))
  (define-values (tokens ours stop) (our-cut s))
  (define-values (theirs their-stop) (antlr-cut a))
  (tally! 'texts)
  (unless (zero? (asked-ambiguities a)) (tally! 'ambiguous) (keep! (cons group 'ambiguous) s))
  (define same-cut? (and (equal? ours theirs) (equal? stop their-stop)))
  (cond
    [same-cut? (tally! 'same-tokens)]
    [(comma-class? s ours theirs) (tally! 'comma) (keep! (cons group 'comma) s)]
    [else (tally! 'other-tokens) (unexplained! s (list theirs their-stop) (list ours stop))])
  ;; the parsers, on the same tokens: the tokenizer's when the two cut alike, else ANTLR's
  (cond
    [(or stop their-stop) (tally! 'not-tokens)]
    [else
     (define mine (if same-cut? (reading tokens ours) (reading (as-tokens s theirs) theirs)))
     (define its (antlr-reading a))
     (tally! 'parsed)
     (cond
       [(equal? mine its)
        (if (eq? (car mine) 'reads) (tally! 'both-read) (tally! 'both-refuse))]
       ;; a code list of one code: ANTLR refuses at its `}`, the parser in use reads on
       [(and (eq? (car its) 'refuses) (memv (cdr its) (singleton-closes theirs))
             (or (eq? (car mine) 'reads) (eq? (cdr mine) 'end) (> (cdr mine) (cdr its))))
        (if (eq? (car mine) 'reads)
            (begin (tally! 'singleton-read) (keep! (cons group 'singleton-read) s))
            (begin (tally! 'singleton-refused-later) (keep! (cons group 'singleton-refused-later) s)))]
       [else (tally! 'other-parse) (unexplained! s its mine)])
     ;; on a text of the comma class, what the two readings of the TEXT come to: the tokenizer's
     ;; cut read by the parser in use, ANTLR's cut read by ANTLR's parser
     (unless same-cut?
       (define own (reading tokens ours))
       (define name (string->symbol (format "comma: here ~a, ANTLR ~a" (car own) (car its))))
       (tally! name) (keep! (cons group name) s))]))

(cond
  [(not (and jar (file-exists? jar) java javac))
   (printf "  ANTLR: not asked (set VCL_ANTLR to antlr-4.13.2-complete.jar, with java and javac on the PATH)\n")]
  [else
   (define groups
     (list (cons "examples" examples)
           (cons "printed" printed)
           (cons "generated" generated)
           (cons "mutants" mutants)
           (cons "comma" comma-texts)
           (cons "token sequences" (token-sequences 4))
           (cons "characters" (strings-over characters 4))
           (cons "URI characters" (strings-over uri-characters 6))))
   (define texts (append* (map cdr groups)))
   ;; the group of each text, in the texts' order
   (define group-of (append* (for/list ([group (in-list groups)]) (map (lambda (s) (car group)) (cdr group)))))
   (define answered
     (ask texts (lambda (s a)
                  (compare! (car group-of) s a)
                  (set! group-of (cdr group-of)))))
   (test-case "ANTLR answered for every text"
     (check-equal? answered (length texts)))
   (define names '(texts same-tokens comma other-tokens not-tokens parsed both-read both-refuse singleton-read singleton-refused-later other-parse ambiguous))
   (define comma-names
     (sort (remove-duplicates (for/list ([(name n) (in-hash counts)] #:when (regexp-match? #rx"^comma:" (symbol->string (cdr name)))) (cdr name)))
           symbol<?))
   (define (numbers group names) (for/list ([name (in-list names)]) (counted (cons group name))))
   (when (getenv "VCL_ANTLR_VERBOSE")
     (for ([group (in-list (cons "all" (map car groups)))])
       (printf "  ~a: ~a\n" group
               (string-join (for/list ([name (in-list (append names comma-names))] #:unless (zero? (counted (cons group name))))
                              (format "~a ~a" name (counted (cons group name))))
                            ", ")))
     (for ([(name texts) (in-hash kept)]) (printf "  e.g. ~a, ~a: ~s\n" (car name) (cdr name) texts)))
   (test-case "no difference but the two classes"
     (check-equal? unexplained '())
     (check-equal? (numbers "all" '(other-tokens other-parse)) '(0 0)))
   (test-case "the g4 reads no text two ways: ANTLR, asked for exact detection, reports no ambiguity"
     (check-equal? (counted (cons "all" 'ambiguous)) 0 (format "~s" (for/list ([(name texts) (in-hash kept)] #:when (eq? (cdr name) 'ambiguous)) texts))))
   (test-case "the specification's examples, and what the printer and the decompiler write: ANTLR's tokens"
     ;; in neither class by the lexer: every one is cut the same
     (check-equal? (numbers "examples" '(texts same-tokens both-read)) '(60 60 60))
     (check-equal? (counted (cons "printed" 'same-tokens)) (counted (cons "printed" 'texts)))
     (check-true (> (counted (cons "printed" 'texts)) 1000)))
   (test-case "the numbers TESTING.md and CLAUDE.md say"
     (check-equal? (numbers "all" '(texts same-tokens comma not-tokens parsed both-read both-refuse singleton-read singleton-refused-later))
                   '(1985890 1982034 3856 1495952 489938 6527 483173 100 138))
     ;; the `comma` class by what each side makes of the text: read by both (never the same
     ;; way: the tokens differ), read here alone, read by ANTLR alone, refused by both
     (check-equal? comma-names '(|comma: here reads, ANTLR reads| |comma: here reads, ANTLR refuses|
                                 |comma: here refuses, ANTLR reads| |comma: here refuses, ANTLR refuses|))
     (check-equal? (numbers "all" comma-names) '(30 275 6 1146))
     (check-equal? (cons (length comma-texts) (numbers "comma" comma-names)) '(337 30 275 1 29)))
   (printf "  ANTLR: ~a texts. TOKENS: the same on ~a; ~a of the `comma` class (a URI read on through a comma). \
Of the ~a that are tokens throughout — the parser in use given ANTLR's tokens where the two cut otherwise — \
both read ~a, nested the same way; both refuse ~a, at the same token; ~a of the `singleton` class \
(a code list of one code: ~a read here and refused by ANTLR at its `}`, ~a refused here further on)\n"
           (counted (cons "all" 'texts)) (counted (cons "all" 'same-tokens)) (counted (cons "all" 'comma))
           (counted (cons "all" 'parsed)) (counted (cons "all" 'both-read)) (counted (cons "all" 'both-refuse))
           (+ (counted (cons "all" 'singleton-read)) (counted (cons "all" 'singleton-refused-later)))
           (counted (cons "all" 'singleton-read)) (counted (cons "all" 'singleton-refused-later)))
   (printf "  ANTLR: the `comma` class, text by text, each side with its own tokens: ~a\n"
           (string-join (for/list ([name (in-list comma-names)]) (format "~a ~a" (substring (symbol->string name) 7) (counted (cons "all" name)))) "; "))
   (printf "  ANTLR: of the ~a texts with a comma written against a URI: ~a\n" (length comma-texts)
           (string-join (for/list ([name (in-list comma-names)]) (format "~a ~a" (substring (symbol->string name) 7) (counted (cons "comma" name)))) "; "))])
