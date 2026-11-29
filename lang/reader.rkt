#lang s-exp syntax/module-reader

;;; reader.rkt — the #lang vcl reader.
;;;
;;; A .vcl file is ONE VCL expression (whitespace-trimmed; the spec prohibits newlines inside an
;;; expression, but the file may end with one). The reader parses it and compiles it to its
;;; compose and its ValueSet, and emits (vcl-module-form text expression compose valueset): the
;;; module language vcl/base keeps them, so a built module compiles nothing when it is loaded.
;;; An expression that does not parse, or that a compose cannot hold (`a;b`: codes of no system),
;;; is a syntax error at the character the parser stopped at, or at the term: the expression's
;;; place in the file plus the diagnostic's place in the expression.

vcl/base

#:read        vcl-read
#:read-syntax vcl-read-syntax
#:whole-body-readers? #t

(require (only-in racket/port port->string)
         (only-in racket/string string-trim)
         (only-in vcl/parser/parse parse-vcl)
         (only-in vcl/compile vcl->compose vcl->valueset)
         (only-in fhir/result/result ok? ok-value err-error validation-error-message)
         (only-in fhir/diagnostic attached-diagnostic diagnostic-message diagnostic-loc
                  loc-line loc-column loc-position loc-span))

(define (vcl-read-syntax src in)
  ;; the expression's place in the file (after leading whitespace), so an error is reported at its
  ;; line and column there
  (port-count-lines! in)
  (let skip () (when (and (char? (peek-char in)) (char-whitespace? (peek-char in))) (read-char in) (skip)))
  (define-values (line col pos) (port-next-location in))
  (define text (string-trim (port->string in)))
  (define compose (vcl->compose text))
  (unless (ok? compose) (refuse! (err-error compose) text src line col pos))
  (list (datum->syntax #f (list 'vcl-module-form text
                                (ok-value (parse-vcl text)) (ok-value compose) (ok-value (vcl->valueset text))))))

;; refuse! : error text source line column position -> raises   the syntax error, at the
;; diagnostic's place in the file when it has one, else at the expression
(define (refuse! e text src line col pos)
  (define d (attached-diagnostic e))
  (define l (and d (diagnostic-loc d)))
  (define (at line col pos span) (datum->syntax #f text (list src line col pos span)))
  (if (and l line (loc-line l) (loc-column l))
      (raise-syntax-error
       'vcl (diagnostic-message d)
       (at (+ line (sub1 (loc-line l)))                  ; (one line: the spec forbids newlines)
           (+ col (sub1 (loc-column l)))
           (and pos (loc-position l) (+ pos (sub1 (loc-position l))))
           (or (loc-span l) 1)))
      (raise-syntax-error 'vcl (validation-error-message e) (at line col pos (string-length text)))))

(define (vcl-read in)
  (map syntax->datum (vcl-read-syntax #f in)))
