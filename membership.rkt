#lang racket/base

;;; membership.rkt — a VCL expression as the Core IR's membership-program (docs/core-ir.md phase 7):
;;; the expression compiles to a compose (compile.rkt), the compose is expanded by the terminology
;;; service against the code systems it is given, and the expansion is lowered to a membership-
;;; program (fhir/ir/membership: a table by system and code, with what cannot be decided marked).
;;; Opt-in: nothing in vcl calls it.
;;;
;;; The terminology service is fhir-tx's, which depends on vcl: it is loaded by name, as
;;; workspace.rkt loads `$expand`, and its absence is said.

(require racket/contract
         (only-in fhir/result/result ok err ok? err? result?)
         (only-in fhir/spec-package spec-package-path)
         "compile.rkt")

(provide
 (contract-out
  ;; vcl->membership : String [#:resolver Resolver] -> Result<MembershipProgram>
  [vcl->membership (->* (string?) (#:resolver (or/c #f procedure?)) result?)]))

;; service : Symbol -> Any   an export of fhir-tx's terminology service, or an error saying it is
;; not installed
(define (service name)
  (with-handlers ([exn:fail:filesystem:missing-module?
                   (lambda (_) (error 'vcl->membership "fhir-tx (the terminology service) is not installed: a value set is expanded there"))])
    (dynamic-require 'fhir/terminology/service name)))

;; default-resolver : -> Resolver   the code systems of FHIR R5's core package
(define (default-resolver)
  ((service 'packages->resolver) (list (spec-package-path "hl7.fhir.r5.core.tgz"))))

;; vcl->membership : String [#:resolver Resolver] -> Result<MembershipProgram>
;; the expression's compose expanded over `resolver` (default: R5's core package) and lowered; the
;; compiler's error when the expression is no compose (positioned, as vcl->compose says it); an
;; error when the expansion is refused
(define (vcl->membership text #:resolver [resolver #f])
  (define compose (vcl->compose text))
  (cond
    [(err? compose) compose]
    [else
     (define program ((service 'membership-program-of) (or resolver (default-resolver)) (implicit-url text)))
     (or (and program (ok program))
         (error 'vcl->membership "the value set the expression defines does not expand: ~a" text))]))

(module+ test
  (require rackunit (only-in fhir/result/result ok-value err-error) racket/list)
  (define tx? (with-handlers ([exn:fail? (lambda (_) #f)]) (dynamic-require 'fhir/terminology/service 'membership-program-of) #t))
  (cond
    [(not tx?) (eprintf "note: fhir-tx is not installed; vcl->membership is not tested\n")]
    [else
     (define ast-ref (dynamic-require 'fhir/ir/ast 'membership-program-table))
     (define entries (dynamic-require 'fhir/ir/membership 'membership-table-entries))
     (define code-of (dynamic-require 'fhir/ir/membership 'member-entry-code))
     (define verify (dynamic-require 'fhir/ir/membership 'verify-membership))
     (define r (vcl->membership "(http://hl7.org/fhir/administrative-gender)(male;female)"))
     (check-true (ok? r))
     (check-equal? (verify (ok-value r)) '())
     (check-equal? (sort (map code-of (entries (ast-ref (ok-value r)))) string<?) '("female" "male"))
     ;; a filter over a code system with content here: every code it selects
     (define all (vcl->membership "(http://hl7.org/fhir/administrative-gender)*"))
     (check-true (ok? all))
     (check-equal? (length (entries (ast-ref (ok-value all)))) 4)
     ;; an expression that is no compose: the compiler's error, untouched
     (check-true (err? (vcl->membership "a;b")))
     (check-true (err? (vcl->membership "(http://x)a;")))]))
