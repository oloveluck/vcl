#lang racket/base

;;; module-test.rkt — a `#lang vcl` file as a built module.
;;;
;;; The expression is parsed and compiled when the module is BUILT, and the built module holds the
;;; results: it loads with neither the parser nor the compiler, and what it provides is what the
;;; functions give for the same text. An expression that does not compile fails the build, at the
;;; character. (Until 2026-11-29 no test built a `#lang vcl` module at all: a slip in the module
;;; language's template passed the whole suite.)

(require rackunit racket/file compiler/cm
         (only-in vcl/parser/parse parse-vcl)
         (only-in vcl/compile vcl->compose vcl->valueset)
         (only-in fhir/result/result ok-value))

(define dir (make-temporary-directory "vcl-module-~a"))
(define (write! name text)
  (define file (build-path dir name))
  (call-with-output-file file #:exists 'truncate (lambda (o) (void (write-string text o))))
  file)

(define text "(http://loinc.org)(4548-4;17856-6);^http://example.org/ValueSet/labs")
(define file (write! "a1c.vcl" (string-append "#lang vcl\n" text "\n")))

;; built : path -> (values source expression compose valueset parser? compiler? found)
;; the module built as `raco make` builds it, then loaded in a namespace of its own
(define (built file)
  (parameterize ([current-namespace (make-base-empty-namespace)])
    (managed-compile-zo file))
  (parameterize ([current-namespace (make-base-empty-namespace)])
    (define (the name) (dynamic-require file name))
    (define valueset (the 'valueset))
    (values (the 'source) (the 'expression) (the 'compose) valueset
            (module-declared? '(lib "vcl/parser/parse.rkt") #f)
            (module-declared? '(lib "vcl/compile.rkt") #f)
            ;; requiring the module registers its value set by url
            ((dynamic-require 'fhir/registry 'registered-resource) "ValueSet" (hash-ref valueset 'url)))))

(define-values (source expression compose valueset parser? compiler? found) (built file))
(check-equal? source text)
(check-equal? expression (ok-value (parse-vcl text)))
(check-equal? compose (ok-value (vcl->compose text)))
(check-equal? valueset (ok-value (vcl->valueset text)))
(check-false parser? "a built module loads without the parser")
(check-false compiler? "a built module loads without the compiler")
(check-equal? found valueset "the module's value set resolves by its url")

;; an expression a compose cannot hold fails the build, at the term in the file
(define bad (write! "bad.vcl" "#lang vcl\n(http://loinc.org)a;b\n"))
(define failure
  (with-handlers ([exn:fail:syntax? values])
    (parameterize ([current-namespace (make-base-empty-namespace)]) (managed-compile-zo bad))
    #f))
(check-true (exn:fail:syntax? failure))
(when failure
  (check-regexp-match #rx"requires a \\(system\\) prefix" (exn-message failure))
  (define at (car (exn:fail:syntax-exprs failure)))
  (check-equal? (list (syntax-line at) (syntax-column at)) '(2 20)))

;; and one that does not parse, at the character the parser stopped at
(define worse (write! "worse.vcl" "#lang vcl\n(http://loinc.org)(a;\n"))
(check-exn exn:fail:syntax?
           (lambda () (parameterize ([current-namespace (make-base-empty-namespace)]) (managed-compile-zo worse))))

(delete-directory/files dir)
